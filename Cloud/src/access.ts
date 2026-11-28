// Who can see an upload.
//
// - "public": anyone with the link (no row in upload_access; the default).
// - "private": only the owner's signed-in browsers (and Glint on the owner's Macs).
// - "password": anyone who types the password once (a cookie remembers it for 30 days).
// - "invite": people with an invite link. Each invite link works in the first browser that opens it, which then keeps
//   a cookie for that file; the owner can revoke an invite, and that browser loses access.
// The owner always sees their own uploads (when signed in to the library in that browser).

import { authenticateBrowser, cookie, deviceName, recordFailure, tooManyFailures, type Account } from "./accounts";
import type { Env, Upload } from "./index";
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

export async function accessOf(env: Env, uploadID: string): Promise<Access> {
  return (await env.DB.prepare("SELECT visibility, password_hash FROM upload_access WHERE upload_id = ?")
    .bind(uploadID).first<Access>()) ?? publicAccess;
}

/** Whether this request may see the upload (its page and its file). */
export async function canView(request: Request, env: Env, row: Upload, access: Access): Promise<boolean> {
  if (access.visibility === "public") return true;
  const owner = await authenticateBrowser(request, env);
  if (owner?.id === row.install_id) return true;
  if (access.visibility === "password") {
    return cookie(request, `gc_pw_${row.id}`) === (await passwordTicket(env, row.id, access.password_hash ?? ""));
  }
  if (access.visibility === "invite") {
    const claim = cookie(request, `gc_inv_${row.id}`);
    if (!claim) return false;
    const invite = await env.DB.prepare("SELECT id FROM invites WHERE upload_id = ? AND claim_hash = ?")
      .bind(row.id, await sha256(claim)).first();
    return invite !== null;
  }
  return false;
}

/** What someone without access sees: a password form, "ask for an invite", or "sign in". */
export function locked(row: Upload, access: Access, problem = "", status = 401): Response {
  return html(lockedPage(row.id, access.visibility, problem), status, { "Cache-Control": "no-store" });
}

/** The password form's answer: a right password sets the cookie. Wrong ones count against the network. */
export async function unlock(request: Request, env: Env, row: Upload, access: Access): Promise<Response> {
  if (access.visibility !== "password" || !access.password_hash) return redirect(`/${row.id}`);
  if (await tooManyFailures(request, env)) return locked(row, access, "Too many wrong passwords from this network. Try again in an hour.", 429);
  const form = await request.formData().catch(() => null);
  const password = String(form?.get("password") ?? "");
  if (!(await passwordMatches(env, password, access.password_hash))) {
    await recordFailure(request, env);
    return locked(row, access, "That password isn't right.", 403);
  }
  const ticket = await passwordTicket(env, row.id, access.password_hash);
  return redirect(`/${row.id}`, { "Set-Cookie": viewerCookie(`gc_pw_${row.id}`, ticket) });
}

/** An invite link: the first browser that opens it claims it and gets a cookie for the file. */
export async function claimInvite(request: Request, env: Env, row: Upload, token: string): Promise<Response> {
  const invite = await env.DB.prepare("SELECT id, claim_hash FROM invites WHERE upload_id = ? AND token_hash = ?")
    .bind(row.id, await sha256(token)).first<{ id: string; claim_hash: string | null }>();
  const access = await accessOf(env, row.id);
  if (!invite || access.visibility !== "invite") {
    return locked(row, { visibility: "invite", password_hash: null }, "This invite isn't valid any more. Ask for a new one.", 403);
  }
  const mine = cookie(request, `gc_inv_${row.id}`);
  if (invite.claim_hash) {
    if (mine && (await sha256(mine)) === invite.claim_hash) return redirect(`/${row.id}`);
    return locked(row, access, "This invite was already opened in another browser. Each invite works in one browser: ask for a new one.", 403);
  }
  const claim = randomString(32);
  await env.DB.prepare("UPDATE invites SET claim_hash = ?, claimed_at = ?, claimed_name = ? WHERE id = ? AND claim_hash IS NULL")
    .bind(await sha256(claim), now(), deviceName(request, "browser"), invite.id).run();
  return redirect(`/${row.id}`, { "Set-Cookie": viewerCookie(`gc_inv_${row.id}`, claim) });
}

// MARK: Changing access (Glint's API and the library)

/** Sets who can see an upload. A password is required for "password" (unless one is set already). */
export async function setAccess(env: Env, uploadID: string, visibility: string, password?: string): Promise<string | null> {
  if (!["public", "private", "password", "invite"].includes(visibility)) return "Unknown setting.";
  if (visibility === "public") {
    await env.DB.prepare("DELETE FROM upload_access WHERE upload_id = ?").bind(uploadID).run();
    return null;
  }
  let hash: string | null = null;
  if (visibility === "password") {
    if (password) {
      if (password.length < 4) return "The password needs at least 4 characters.";
      hash = await hashPassword(env, password.slice(0, 200));
    } else {
      hash = (await accessOf(env, uploadID)).password_hash;
      if (!hash) return "Please choose a password.";
    }
  }
  await env.DB.prepare(
    `INSERT INTO upload_access (upload_id, visibility, password_hash, updated_at) VALUES (?, ?, ?, ?)
     ON CONFLICT (upload_id) DO UPDATE SET visibility = excluded.visibility, password_hash = excluded.password_hash, updated_at = excluded.updated_at`,
  ).bind(uploadID, visibility, hash, now()).run();
  return null;
}

/** /v1/uploads/<id>/access and /v1/uploads/<id>/invites[/<invite>] for Glint. */
export async function accessAPI(request: Request, account: Account, env: Env, url: URL): Promise<Response | null> {
  const match = url.pathname.match(/^\/v1\/uploads\/([A-Za-z0-9]{10})\/(access|invites)(?:\/([A-Za-z0-9]{10}))?$/);
  if (!match) return null;
  const [, id, what, inviteID] = match;
  const owned = await env.DB.prepare("SELECT id FROM uploads WHERE id = ? AND install_id = ?").bind(id, account.id).first();
  if (!owned) return json({ error: "not_found", message: "This upload doesn't exist any more." }, 404);

  if (what === "access" && request.method === "GET") return json(await describeAccess(env, id, url.origin));
  if (what === "access" && request.method === "PUT") {
    const body = await request.json<{ visibility?: string; password?: string }>().catch(() => ({}) as never);
    const problem = await setAccess(env, id, body.visibility ?? "", body.password);
    return problem ? json({ error: "invalid", message: problem }, 400) : json(await describeAccess(env, id, url.origin));
  }
  if (what === "invites" && request.method === "POST" && !inviteID) {
    const body = await request.json<{ label?: string }>().catch(() => ({}) as never);
    return json(await createInvite(env, id, String(body.label ?? "").slice(0, 80), url.origin), 201);
  }
  if (what === "invites" && request.method === "DELETE" && inviteID) {
    await env.DB.prepare("DELETE FROM invites WHERE id = ? AND upload_id = ?").bind(inviteID, id).run();
    return json(await describeAccess(env, id, url.origin));
  }
  return json({ error: "not_found", message: "Unknown request." }, 404);
}

export async function describeAccess(env: Env, uploadID: string, origin: string) {
  const access = await accessOf(env, uploadID);
  const { results } = await env.DB.prepare(
    "SELECT id, label, created_at, claimed_at, claimed_name FROM invites WHERE upload_id = ? ORDER BY created_at",
  ).bind(uploadID).all<Invite>();
  return {
    visibility: access.visibility,
    hasPassword: !!access.password_hash,
    url: `${origin}/${uploadID}`,
    invites: results.map((i) => ({
      id: i.id, label: i.label, createdAt: iso(i.created_at),
      claimedAt: i.claimed_at ? iso(i.claimed_at) : null, claimedBy: i.claimed_name,
    })),
  };
}

/** A new invite link (only its hash is kept, so the link is shown this once). */
export async function createInvite(env: Env, uploadID: string, label: string, origin: string) {
  const token = randomString(24);
  const id = randomString(10);
  await env.DB.prepare("INSERT INTO invites (id, upload_id, token_hash, label, created_at) VALUES (?, ?, ?, ?, ?)")
    .bind(id, uploadID, await sha256(token), label, now()).run();
  return { id, url: `${origin}/${uploadID}/invite/${token}` };
}

/** Rows to delete with an upload. */
export function forgetAccess(env: Env, uploadID: string): D1PreparedStatement[] {
  return [
    env.DB.prepare("DELETE FROM upload_access WHERE upload_id = ?").bind(uploadID),
    env.DB.prepare("DELETE FROM invites WHERE upload_id = ?").bind(uploadID),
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
async function passwordTicket(env: Env, uploadID: string, passwordHash: string): Promise<string> {
  return sha256(`ticket:${uploadID}:${passwordHash}:${env.IP_SALT ?? ""}`);
}

function viewerCookie(name: string, value: string): string {
  return `${name}=${value}; Path=/; Secure; HttpOnly; SameSite=Lax; Max-Age=${cookieDays * 86_400}`;
}

function iso(seconds: number): string {
  return new Date(seconds * 1000).toISOString();
}
