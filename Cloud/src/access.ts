// Who can see an upload or a collection.
//
// - "public": anyone with the link (no row in upload_access; the default).
// - "private": only the owner's signed-in browsers (and Glint on the owner's Macs).
// - "password": anyone who types the password once (a cookie remembers it for 30 days).
// - "invite": people with an invite link. Each invite link works in the first browser that opens it, which then keeps
//   a cookie for that file; the owner can revoke an invite, and that browser loses access.
// The owner always sees their own uploads (when signed in to the library in that browser).
//
// Uploads and collections share these rules. Rows are keyed by the upload's id, or "c:" + the collection's id.

import { authenticateBrowser, cookie, deviceName, recordFailure, tooManyFailures, type Account } from "./accounts";
import type { Env, Upload } from "./index";

/** What access is about: an upload or a collection, its owner, and its page. */
export interface Target {
  key: string;
  owner: string;
  path: string;
  kind: "file" | "collection";
}

export function uploadTarget(row: Pick<Upload, "id" | "install_id">): Target {
  return { key: row.id, owner: row.install_id, path: `/${row.id}`, kind: "file" };
}

export function collectionTarget(collection: { id: string; account_id: string }): Target {
  return { key: `c:${collection.id}`, owner: collection.account_id, path: `/c/${collection.id}`, kind: "collection" };
}

/** Cookie names can't hold ":". */
function cookieKey(target: Target): string {
  return target.key.replace(":", "_");
}
import { lockedPage } from "./pages";
import { html, json, now, randomString, redirect, sha256 } from "./util";

export type Visibility = "public" | "private" | "password" | "invite";

export interface Access {
  visibility: Visibility;
  password_hash: string | null;
}

interface Invite {
  id: string;
  label: string;
  created_at: number;
  claimed_at: number | null;
  claimed_name: string | null;
}

const publicAccess: Access = { visibility: "public", password_hash: null };
const cookieDays = 30;

export async function accessOf(env: Env, key: string): Promise<Access> {
  return (await env.DB.prepare("SELECT visibility, password_hash FROM upload_access WHERE upload_id = ?")
    .bind(key).first<Access>()) ?? publicAccess;
}

/** Whether this request may see the target (a file's page and file, or a collection with its files). */
export async function canView(request: Request, env: Env, target: Target, access: Access): Promise<boolean> {
  if (access.visibility === "public") return true;
  const owner = await authenticateBrowser(request, env);
  if (owner?.id === target.owner) return true;
  if (access.visibility === "password") {
    return cookie(request, `gc_pw_${cookieKey(target)}`) === (await passwordTicket(env, target.key, access.password_hash ?? ""));
  }
  if (access.visibility === "invite") {
    const claim = cookie(request, `gc_inv_${cookieKey(target)}`);
    if (!claim) return false;
    const invite = await env.DB.prepare("SELECT id FROM invites WHERE upload_id = ? AND claim_hash = ?")
      .bind(target.key, await sha256(claim)).first();
    return invite !== null;
  }
  return false;
}

/** What someone without access sees: a password form, "ask for an invite", or "sign in". */
export function locked(target: Target, access: Access, problem = "", status = 401): Response {
  return html(lockedPage(target.path, target.kind, access.visibility, problem), status, { "Cache-Control": "no-store" });
}

/** The password form's answer: a right password sets the cookie. Wrong ones count against the network. */
export async function unlock(request: Request, env: Env, target: Target, access: Access): Promise<Response> {
  if (access.visibility !== "password" || !access.password_hash) return redirect(target.path);
  if (await tooManyFailures(request, env)) return locked(target, access, "Too many wrong passwords from this network. Try again in an hour.", 429);
  const form = await request.formData().catch(() => null);
  const password = String(form?.get("password") ?? "");
  if (!(await passwordMatches(env, password, access.password_hash))) {
    await recordFailure(request, env);
    return locked(target, access, "That password isn't right.", 403);
  }
  const ticket = await passwordTicket(env, target.key, access.password_hash);
  return redirect(target.path, { "Set-Cookie": viewerCookie(`gc_pw_${cookieKey(target)}`, ticket) });
}

/** An invite link: the first browser that opens it claims it and gets a cookie for the target. */
export async function claimInvite(request: Request, env: Env, target: Target, token: string): Promise<Response> {
  const invite = await env.DB.prepare("SELECT id, claim_hash FROM invites WHERE upload_id = ? AND token_hash = ?")
    .bind(target.key, await sha256(token)).first<{ id: string; claim_hash: string | null }>();
  const access = await accessOf(env, target.key);
  if (!invite || access.visibility !== "invite") {
    return locked(target, { visibility: "invite", password_hash: null }, "This invite isn't valid any more. Ask for a new one.", 403);
  }
  const mine = cookie(request, `gc_inv_${cookieKey(target)}`);
  if (invite.claim_hash) {
    if (mine && (await sha256(mine)) === invite.claim_hash) return redirect(target.path);
    return locked(target, access, "This invite was already opened in another browser. Each invite works in one browser: ask for a new one.", 403);
  }
  const claim = randomString(32);
  await env.DB.prepare("UPDATE invites SET claim_hash = ?, claimed_at = ?, claimed_name = ? WHERE id = ? AND claim_hash IS NULL")
    .bind(await sha256(claim), now(), deviceName(request, "browser"), invite.id).run();
  return redirect(target.path, { "Set-Cookie": viewerCookie(`gc_inv_${cookieKey(target)}`, claim) });
}

// MARK: Changing access (Glint's API and the library)

/** Sets who can see an upload or collection (`key`). A password is required for "password" (unless one is set already). */
export async function setAccess(env: Env, key: string, visibility: string, password?: string): Promise<string | null> {
  if (!["public", "private", "password", "invite"].includes(visibility)) return "Unknown setting.";
  if (visibility === "public") {
    await env.DB.prepare("DELETE FROM upload_access WHERE upload_id = ?").bind(key).run();
    return null;
  }
  let hash: string | null = null;
  if (visibility === "password") {
    if (password) {
      if (password.length < 4) return "The password needs at least 4 characters.";
      hash = await hashPassword(env, password.slice(0, 200));
    } else {
      hash = (await accessOf(env, key)).password_hash;
      if (!hash) return "Please choose a password.";
    }
  }
  await env.DB.prepare(
    `INSERT INTO upload_access (upload_id, visibility, password_hash, updated_at) VALUES (?, ?, ?, ?)
     ON CONFLICT (upload_id) DO UPDATE SET visibility = excluded.visibility, password_hash = excluded.password_hash, updated_at = excluded.updated_at`,
  ).bind(key, visibility, hash, now()).run();
  return null;
}

/**
 * /v1/uploads/<id>/access, /v1/collections/<id>/access and their /invites[/<invite>] for Glint: who can see it,
 * and invite links.
 */
export async function accessAPI(request: Request, account: Account, env: Env, url: URL): Promise<Response | null> {
  const match = url.pathname.match(/^\/v1\/(uploads|collections)\/([A-Za-z0-9]{10})\/(access|invites)(?:\/([A-Za-z0-9]{10}))?$/);
  if (!match) return null;
  const [, kind, id, what, inviteID] = match;
  const target = kind === "uploads"
    ? await env.DB.prepare("SELECT id, install_id FROM uploads WHERE id = ? AND install_id = ?").bind(id, account.id)
      .first<{ id: string; install_id: string }>().then((r) => r && uploadTarget(r))
    : await env.DB.prepare("SELECT id, account_id FROM collections WHERE id = ? AND account_id = ?").bind(id, account.id)
      .first<{ id: string; account_id: string }>().then((r) => r && collectionTarget(r));
  if (!target) return json({ error: "not_found", message: "This doesn't exist any more." }, 404);

  if (what === "access" && request.method === "GET") return json(await describeAccess(env, target, url.origin));
  if (what === "access" && request.method === "PUT") {
    const body = await request.json<{ visibility?: string; password?: string }>().catch(() => ({}) as never);
    const problem = await setAccess(env, target.key, body.visibility ?? "", body.password);
    return problem ? json({ error: "invalid", message: problem }, 400) : json(await describeAccess(env, target, url.origin));
  }
  if (what === "invites" && request.method === "POST" && !inviteID) {
    const body = await request.json<{ label?: string }>().catch(() => ({}) as never);
    return json(await createInvite(env, target, String(body.label ?? "").slice(0, 80), url.origin), 201);
  }
  if (what === "invites" && request.method === "DELETE" && inviteID) {
    await env.DB.prepare("DELETE FROM invites WHERE id = ? AND upload_id = ?").bind(inviteID, target.key).run();
    return json(await describeAccess(env, target, url.origin));
  }
  return json({ error: "not_found", message: "Unknown request." }, 404);
}

export async function describeAccess(env: Env, target: Target, origin: string) {
  const access = await accessOf(env, target.key);
  const { results } = await env.DB.prepare(
    "SELECT id, label, created_at, claimed_at, claimed_name FROM invites WHERE upload_id = ? ORDER BY created_at",
  ).bind(target.key).all<Invite>();
  return {
    visibility: access.visibility,
    hasPassword: !!access.password_hash,
    url: `${origin}${target.path}`,
    invites: results.map((i) => ({
      id: i.id, label: i.label, createdAt: iso(i.created_at),
      claimedAt: i.claimed_at ? iso(i.claimed_at) : null, claimedBy: i.claimed_name,
    })),
  };
}

/** A new invite link (only its hash is kept, so the link is shown this once). */
export async function createInvite(env: Env, target: Target, label: string, origin: string) {
  const token = randomString(24);
  const id = randomString(10);
  await env.DB.prepare("INSERT INTO invites (id, upload_id, token_hash, label, created_at) VALUES (?, ?, ?, ?, ?)")
    .bind(id, target.key, await sha256(token), label, now()).run();
  return { id, url: `${origin}${target.path}/invite/${token}` };
}

/** Rows to delete with an upload (its id) or a collection ("c:" + its id). */
export function forgetAccess(env: Env, key: string): D1PreparedStatement[] {
  return [
    env.DB.prepare("DELETE FROM upload_access WHERE upload_id = ?").bind(key),
    env.DB.prepare("DELETE FROM invites WHERE upload_id = ?").bind(key),
  ];
}

// MARK: Helpers

/** Salted SHA-256 with the service's secret (fast enough for the free plan's CPU limit; wrong guesses are limited). */
async function hashPassword(env: Env, password: string): Promise<string> {
  const salt = randomString(16);
  return `${salt}$${await sha256(`${salt}:${password}:${env.IP_SALT ?? ""}`)}`;
}

async function passwordMatches(env: Env, password: string, stored: string): Promise<boolean> {
  const [salt, hash] = stored.split("$");
  return (await sha256(`${salt}:${password}:${env.IP_SALT ?? ""}`)) === hash;
}

/** What the password cookie holds: changes when the password does, so old cookies stop working. */
async function passwordTicket(env: Env, key: string, passwordHash: string): Promise<string> {
  return sha256(`ticket:${key}:${passwordHash}:${env.IP_SALT ?? ""}`);
}

function viewerCookie(name: string, value: string): string {
  return `${name}=${value}; Path=/; Secure; HttpOnly; SameSite=Lax; Max-Age=${cookieDays * 86_400}`;
}

function iso(seconds: number): string {
  return new Date(seconds * 1000).toISOString();
}
