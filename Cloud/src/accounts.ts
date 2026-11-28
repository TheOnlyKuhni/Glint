// Accounts without email or passwords.
//
// The Mac that registered is the account; more devices join it:
// - "Add a Device" in Glint makes a one-time code (and QR code) valid for 10 minutes. A phone or another browser opens
//   /pair/<code> and gets a session cookie; another Mac enters the code in Glint and gets its own token.
// - Passkeys (made in the web library) sign a browser in again later.
// - The recovery key (shown once in Glint) gets an account back when every device is gone.

import {
  generateAuthenticationOptions,
  generateRegistrationOptions,
  verifyAuthenticationResponse,
  verifyRegistrationResponse,
  type AuthenticationResponseJSON,
  type AuthenticatorTransportFuture,
  type RegistrationResponseJSON,
} from "@simplewebauthn/server";
import { isoBase64URL } from "@simplewebauthn/server/helpers";
import { forgetAccess, setAccess } from "./access";
import { collectionLibraryRoutes, forgetItem, listCollections } from "./collections";
import { forgetText } from "./search";
import type { Env, Install } from "./index";
import { libraryPage, loginPage, pairPage, settingsPage } from "./pages";
import { decodeURIComponentSafe, html, json, now, randomString, redirect, sha256 } from "./util";

/** An install's row plus which of its devices is asking. */
export interface Account extends Install {
  device_id: string;
}

interface Device {
  id: string;
  kind: "mac" | "browser";
  name: string;
  created_at: number;
  last_seen: number;
}

const sessionCookie = "__Host-gc_session";
const pairingSeconds = 600;
/** No 0/O, 1/I/L: codes are typed by hand. */
const codeAlphabet = "ABCDEFGHJKMNPQRSTUVWXYZ23456789";

// MARK: Who's asking

/**
 * The account behind a Mac's Bearer token. Tokens from before accounts existed (`installs.token_hash`) become that
 * account's first device the first time they're used.
 */
export async function authenticateMac(request: Request, env: Env): Promise<Account | null> {
  const token = request.headers.get("Authorization")?.match(/^Bearer (gc_[A-Za-z0-9]+)$/)?.[1];
  if (!token) return null;
  const hash = await sha256(token);
  const name = deviceName(request, "mac");
  let account = await accountForToken(env, hash, "mac");
  if (!account) {
    const install = await env.DB.prepare("SELECT id FROM installs WHERE token_hash = ?").bind(hash).first<{ id: string }>();
    if (!install) return null;
    await env.DB.prepare("INSERT INTO devices (id, account_id, token_hash, kind, name, created_at, last_seen) VALUES (?, ?, ?, 'mac', ?, ?, ?)")
      .bind(randomString(12), install.id, hash, name, now(), now()).run();
    account = await accountForToken(env, hash, "mac");
    if (!account) return null;
  }
  await touch(env, account.device_id, name);
  return account;
}

/** The account behind a browser's session cookie. */
export async function authenticateBrowser(request: Request, env: Env): Promise<Account | null> {
  const token = cookie(request, sessionCookie);
  if (!token) return null;
  const account = await accountForToken(env, await sha256(token), "browser");
  if (account) await touch(env, account.device_id);
  return account;
}

async function accountForToken(env: Env, hash: string, kind: Device["kind"]): Promise<Account | null> {
  return env.DB.prepare(
    `SELECT i.id, i.quota_bytes, i.used_bytes, i.disabled, d.id AS device_id
     FROM devices d JOIN installs i ON i.id = d.account_id WHERE d.token_hash = ? AND d.kind = ?`,
  ).bind(hash, kind).first<Account>();
}

/** Last seen, at most once an hour (no write on every request). */
async function touch(env: Env, deviceID: string, name?: string): Promise<void> {
  await env.DB.prepare("UPDATE devices SET last_seen = ?, name = COALESCE(?, name) WHERE id = ? AND last_seen < ?")
    .bind(now(), name ?? null, deviceID, now() - 3600).run();
}

/** "MacBook Pro" from Glint's header, or "Safari on iPhone" from a browser's User-Agent. */
export function deviceName(request: Request, kind: Device["kind"]): string {
  if (kind === "mac") {
    const sent = decodeURIComponentSafe(request.headers.get("X-Glint-Device") ?? "").replace(/[\u0000-\u001f\u007f]/g, "").trim();
    return sent.slice(0, 80) || "Mac";
  }
  const agent = request.headers.get("User-Agent") ?? "";
  const device = /iPhone/.test(agent) ? "iPhone" : /iPad/.test(agent) ? "iPad" : /Android/.test(agent) ? "Android"
    : /Macintosh/.test(agent) ? "Mac" : /Windows/.test(agent) ? "Windows" : /Linux/.test(agent) ? "Linux" : "Browser";
  const browser = /Edg\//.test(agent) ? "Edge" : /Firefox\//.test(agent) ? "Firefox" : /Chrome\//.test(agent) ? "Chrome"
    : /Safari\//.test(agent) ? "Safari" : "";
  return browser ? `${browser} on ${device}` : device;
}

// MARK: Glint's API (/v1/account/…)

export async function accountAPI(request: Request, account: Account, env: Env, url: URL): Promise<Response | null> {
  const path = url.pathname;
  const method = request.method;
  if (method === "GET" && path === "/v1/account") return describe(account, env);
  if (method === "POST" && path === "/v1/account/pairing") return createPairing(account, env, url.origin);
  if (method === "POST" && path === "/v1/account/web-login") return createWebLogin(account, env, url.origin);
  if (method === "POST" && path === "/v1/account/recovery-key") return createRecoveryKey(account, env);
  if (method === "POST" && path === "/v1/account/join") return join(request, account, env);
  const removal = path.match(/^\/v1\/account\/devices\/([A-Za-z0-9]{12})$/);
  if (method === "DELETE" && removal) return removeDevice(account, removal[1], env);
  return null;
}

/** Devices, passkeys and whether there's a recovery key (Settings › Cloud › Account). */
async function describe(account: Account, env: Env): Promise<Response> {
  const { results } = await env.DB.prepare(
    "SELECT id, kind, name, created_at, last_seen FROM devices WHERE account_id = ? ORDER BY created_at",
  ).bind(account.id).all<Device>();
  const passkeys = await env.DB.prepare("SELECT COUNT(*) AS n FROM passkeys WHERE account_id = ?").bind(account.id).first<{ n: number }>();
  const recovery = await env.DB.prepare("SELECT created_at FROM recovery_keys WHERE account_id = ?").bind(account.id).first<{ created_at: number }>();
  return json({
    devices: results.map((d) => ({
      id: d.id, kind: d.kind, name: d.name, current: d.id === account.device_id,
      addedAt: iso(d.created_at), lastSeen: iso(d.last_seen),
    })),
    passkeys: passkeys?.n ?? 0,
    recoveryKeyCreatedAt: recovery ? iso(recovery.created_at) : null,
  });
}

/** A one-time code for "Add a Device": `url` (for the QR code) adds a browser, the code alone adds a Mac. */
async function createPairing(account: Account, env: Env, origin: string): Promise<Response> {
  const bytes = crypto.getRandomValues(new Uint8Array(8));
  const code = Array.from(bytes, (b) => codeAlphabet[b % codeAlphabet.length]).join("");
  const expires = now() + pairingSeconds;
  await env.DB.batch([
    env.DB.prepare("DELETE FROM pairings WHERE expires_at < ?").bind(now()),
    env.DB.prepare("INSERT INTO pairings (code, account_id, expires_at) VALUES (?, ?, ?)").bind(code, account.id, expires),
  ]);
  return json({ code: formatCode(code), url: `${origin}/pair/${code}`, expiresAt: iso(expires) }, 201);
}

/**
 * "Open Library" in Glint: a link that signs this Mac's browser in with one click. It's opened by Glint directly (never
 * shown or sent anywhere), works once and only for two minutes.
 */
async function createWebLogin(account: Account, env: Env, origin: string): Promise<Response> {
  const bytes = crypto.getRandomValues(new Uint8Array(32));
  const code = Array.from(bytes, (b) => codeAlphabet[b % codeAlphabet.length]).join("");
  await env.DB.prepare("INSERT INTO pairings (code, account_id, expires_at) VALUES (?, ?, ?)").bind(code, account.id, now() + 120).run();
  return json({ url: `${origin}/signin/${code}` }, 201);
}

/** A new recovery key; the old one stops working. Only its hash is kept, so it's shown once. */
async function createRecoveryKey(account: Account, env: Env): Promise<Response> {
  const bytes = crypto.getRandomValues(new Uint8Array(24));
  const raw = Array.from(bytes, (b) => codeAlphabet[b % codeAlphabet.length]).join("");
  const key = raw.match(/.{4}/g)!.join("-");
  await env.DB.prepare(
    "INSERT INTO recovery_keys (account_id, key_hash, created_at) VALUES (?, ?, ?) ON CONFLICT (account_id) DO UPDATE SET key_hash = excluded.key_hash, created_at = excluded.created_at",
  ).bind(account.id, await sha256(normalizeKey(key)), now()).run();
  return json({ key }, 201);
}

/**
 * This Mac joins another account, with a pairing code from one of its devices or with its recovery key. Its own uploads
 * move along; its old account (and that account's other devices) goes away. Answers with the Mac's new token.
 */
async function join(request: Request, account: Account, env: Env): Promise<Response> {
  if (await tooManyFailures(request, env)) {
    return json({ error: "rate_limited", message: "Too many wrong codes from this network. Please try again in an hour." }, 429);
  }
  const body = await request.json<{ code?: unknown; recoveryKey?: unknown }>().catch(() => ({ code: undefined, recoveryKey: undefined }));
  const target = typeof body.code === "string" ? await redeemPairing(env, body.code)
    : typeof body.recoveryKey === "string" ? await accountForRecoveryKey(env, body.recoveryKey) : null;
  if (!target) {
    await recordFailure(request, env);
    return json({ error: "invalid_code", message: "That code or key isn't valid. Codes work for 10 minutes and only once." }, 400);
  }
  if (target === account.id) return json({ error: "same_account", message: "This Mac is already part of that account." }, 409);

  const token = "gc_" + randomString(40);
  await env.DB.batch([
    env.DB.prepare("UPDATE uploads SET install_id = ? WHERE install_id = ?").bind(target, account.id),
    env.DB.prepare("UPDATE installs SET used_bytes = used_bytes + ? WHERE id = ?").bind(account.used_bytes, target),
    env.DB.prepare("UPDATE space_requests SET install_id = ? WHERE install_id = ?").bind(target, account.id),
    env.DB.prepare("UPDATE collections SET account_id = ? WHERE account_id = ?").bind(target, account.id),
    ...forgetAccount(env, account.id),
    env.DB.prepare("INSERT INTO devices (id, account_id, token_hash, kind, name, created_at, last_seen) VALUES (?, ?, ?, 'mac', ?, ?, ?)")
      .bind(randomString(12), target, await sha256(token), deviceName(request, "mac"), now(), now()),
  ]);
  return json({ token });
}

/** Deletes an account's own rows (not its uploads, which the caller moves or deletes first). */
function forgetAccount(env: Env, accountID: string): D1PreparedStatement[] {
  return ["devices", "pairings", "recovery_keys", "passkeys"].map((table) =>
    env.DB.prepare(`DELETE FROM ${table} WHERE account_id = ?`).bind(accountID),
  ).concat(env.DB.prepare("DELETE FROM installs WHERE id = ?").bind(accountID));
}

/** Signs a device out for good. A device can't remove itself (Glint always keeps "This Mac"). */
async function removeDevice(account: Account, deviceID: string, env: Env): Promise<Response> {
  if (deviceID === account.device_id) return json({ error: "this_device", message: "This device can't remove itself." }, 409);
  await deleteDevice(env, account.id, deviceID);
  return json({ removed: true });
}

async function deleteDevice(env: Env, accountID: string, deviceID: string): Promise<void> {
  const device = await env.DB.prepare("SELECT token_hash FROM devices WHERE id = ? AND account_id = ?")
    .bind(deviceID, accountID).first<{ token_hash: string }>();
  if (!device) return;
  await env.DB.batch([
    env.DB.prepare("DELETE FROM devices WHERE id = ?").bind(deviceID),
    // The account's original Mac token also lives on the install row: retire it there too.
    env.DB.prepare("UPDATE installs SET token_hash = ? WHERE id = ? AND token_hash = ?").bind(`revoked-${randomString(24)}`, accountID, device.token_hash),
  ]);
}

async function redeemPairing(env: Env, code: string): Promise<string | null> {
  const row = await env.DB.prepare("DELETE FROM pairings WHERE code = ? AND expires_at > ? RETURNING account_id")
    .bind(normalizeCode(code), now()).first<{ account_id: string }>();
  return row?.account_id ?? null;
}

async function accountForRecoveryKey(env: Env, key: string): Promise<string | null> {
  const row = await env.DB.prepare("SELECT account_id FROM recovery_keys WHERE key_hash = ?")
    .bind(await sha256(normalizeKey(key))).first<{ account_id: string }>();
  return row?.account_id ?? null;
}

// MARK: Web: pairing, sign-in, the library

export async function webRoutes(request: Request, env: Env, url: URL): Promise<Response | null> {
  const path = url.pathname;
  const method = request.method;
  if (method === "POST" && !sameOrigin(request, url)) return new Response("Forbidden", { status: 403 });

  // Pairing: GET shows the question (link previews don't use the code up), POST adds this browser.
  const pairing = path.match(/^\/pair(?:\/([A-Za-z0-9-]{4,12}))?$/);
  if (pairing) {
    if (method === "GET") return html(pairPage(pairing[1] ? formatCode(normalizeCode(pairing[1])) : "", "", safeNext(url.searchParams.get("next"))));
    const form = await request.formData().catch(() => null);
    const code = String(form?.get("code") ?? pairing[1] ?? "");
    const next = safeNext(String(form?.get("next") ?? ""));
    if (await tooManyFailures(request, env)) return html(pairPage(code, "Too many wrong codes from this network. Try again in an hour.", next), 429);
    const accountID = await redeemPairing(env, code);
    if (!accountID) {
      await recordFailure(request, env);
      return html(pairPage(code, "That code isn't valid. Codes work for 10 minutes and only once: make a new one in Glint.", next), 400);
    }
    return signIn(request, env, accountID, next);
  }

  // Glint's "Open Library": a browser that's already signed in to this account just opens the library (no second
  // device); otherwise it's signed in. One that was signed in to another account switches.
  const webLogin = path.match(/^\/signin\/([A-Z0-9]{32})$/);
  if (webLogin && method === "GET") {
    const accountID = await redeemPairing(env, webLogin[1]);
    if (!accountID) return redirect("/library");
    const current = await authenticateBrowser(request, env);
    const next = safeNext(url.searchParams.get("next"));
    if (current?.id === accountID) return redirect(next);
    if (current) await deleteDevice(env, current.id, current.device_id);
    return signIn(request, env, accountID, next);
  }

  if (path === "/login" && method === "GET") return html(loginPage("", safeNext(url.searchParams.get("next"))), 200, {}, true);
  if (path === "/login/recover" && method === "POST") {
    const form = await request.formData().catch(() => null);
    const next = safeNext(String(form?.get("next") ?? ""));
    if (await tooManyFailures(request, env)) return html(loginPage("Too many wrong keys from this network. Try again in an hour.", next), 429, {}, true);
    const accountID = await accountForRecoveryKey(env, String(form?.get("key") ?? ""));
    if (!accountID) {
      await recordFailure(request, env);
      return html(loginPage("That recovery key isn't valid.", next), 400, {}, true);
    }
    return signIn(request, env, accountID, next);
  }
  if (path === "/webauthn/login/options" && method === "POST") return loginOptions(env, url);
  if (path === "/webauthn/login/verify" && method === "POST") return loginVerify(request, env, url);

  if (!["/library", "/library/collect", "/library/settings", "/logout", "/webauthn/register/options", "/webauthn/register/verify"].includes(path)
    && !/^\/library\/(delete|devices|passkeys|access|collections|settings)\//.test(path)) return null;

  const account = await authenticateBrowser(request, env);
  if (!account) return method === "GET" ? redirect("/login") : json({ error: "unauthorized", message: "Please sign in again." }, 401);

  if (path === "/library" && method === "GET") return library(account, env, url.origin, url.searchParams.get("problem") ?? "");
  if (path === "/library/settings" && method === "GET") return redirect("/library/settings/devices");
  const section = path.match(/^\/library\/settings\/(devices|passkeys)$/);
  if (section && method === "GET") return settings(account, env, section[1] as "devices" | "passkeys");
  if (path === "/logout" && method === "POST") {
    await deleteDevice(env, account.id, account.device_id);
    return redirect("/login", { "Set-Cookie": `${sessionCookie}=; Path=/; Secure; HttpOnly; SameSite=Lax; Max-Age=0` });
  }
  const collections = await collectionLibraryRoutes(request, account, env, url);
  if (collections) return collections;
  if (path === "/webauthn/register/options" && method === "POST") return registerOptions(account, env, url);
  if (path === "/webauthn/register/verify" && method === "POST") return registerVerify(request, account, env, url);

  const change = path.match(/^\/library\/access\/([A-Za-z0-9]{10})$/);
  if (change && method === "POST") {
    const owned = await env.DB.prepare("SELECT id FROM uploads WHERE id = ? AND install_id = ?").bind(change[1], account.id).first();
    if (!owned) return redirect("/library");
    const form = await request.formData().catch(() => null);
    const problem = await setAccess(env, change[1], String(form?.get("visibility") ?? ""), String(form?.get("password") ?? "") || undefined);
    return redirect(problem ? `/library?problem=${encodeURIComponent(problem)}#u-${change[1]}` : `/library#u-${change[1]}`);
  }
  const deletion = path.match(/^\/library\/delete\/([A-Za-z0-9]{10})$/);
  if (deletion && method === "POST") {
    await deleteUpload(env, account.id, deletion[1]);
    return redirect("/library");
  }
  const device = path.match(/^\/library\/devices\/([A-Za-z0-9]{12})\/remove$/);
  if (device && method === "POST") {
    if (device[1] !== account.device_id) await deleteDevice(env, account.id, device[1]);
    return redirect("/library/settings/devices");
  }
  const passkey = path.match(/^\/library\/passkeys\/([A-Za-z0-9_-]{8,})\/remove$/);
  if (passkey && method === "POST") {
    await env.DB.prepare("DELETE FROM passkeys WHERE id = ? AND account_id = ?").bind(passkey[1], account.id).run();
    return redirect("/library/settings/passkeys");
  }
  return new Response("Method not allowed", { status: 405 });
}

/** A new browser device for the account, with its session cookie (a year). */
async function signIn(request: Request, env: Env, accountID: string, next = "/library"): Promise<Response> {
  const token = "gc_" + randomString(40);
  await env.DB.prepare("INSERT INTO devices (id, account_id, token_hash, kind, name, created_at, last_seen) VALUES (?, ?, ?, 'browser', ?, ?, ?)")
    .bind(randomString(12), accountID, await sha256(token), deviceName(request, "browser"), now(), now()).run();
  return redirect(next, { "Set-Cookie": `${sessionCookie}=${token}; Path=/; Secure; HttpOnly; SameSite=Lax; Max-Age=31536000` });
}

async function library(account: Account, env: Env, origin: string, problem: string): Promise<Response> {
  const uploads = await env.DB.prepare(
    `SELECT u.*, COALESCE(a.visibility, 'public') AS visibility FROM uploads u LEFT JOIN upload_access a ON a.upload_id = u.id
     WHERE u.install_id = ? AND u.blocked = 0 AND u.expires_at > ? ORDER BY u.created_at DESC LIMIT 500`,
  ).bind(account.id, now()).all();
  return html(libraryPage({
    origin,
    used: account.used_bytes,
    quota: account.quota_bytes,
    uploads: uploads.results as never,
    collections: await listCollections(env, account.id, origin),
    problem,
  }), 200, { "Cache-Control": "no-store" }, true);
}

/** The library's settings: /library/settings/devices and /library/settings/passkeys. */
async function settings(account: Account, env: Env, section: "devices" | "passkeys"): Promise<Response> {
  const devices = await env.DB.prepare("SELECT id, kind, name, created_at, last_seen FROM devices WHERE account_id = ? ORDER BY created_at")
    .bind(account.id).all<Device>();
  const passkeys = await env.DB.prepare("SELECT id, name, created_at, last_used FROM passkeys WHERE account_id = ? ORDER BY created_at")
    .bind(account.id).all<{ id: string; name: string; created_at: number; last_used: number | null }>();
  return html(settingsPage(section, {
    devices: devices.results.map((d) => ({ ...d, current: d.id === account.device_id })),
    passkeys: passkeys.results,
  }), 200, { "Cache-Control": "no-store" }, true);
}

async function deleteUpload(env: Env, accountID: string, id: string): Promise<void> {
  const row = await env.DB.prepare("SELECT size FROM uploads WHERE id = ? AND install_id = ?").bind(id, accountID).first<{ size: number }>();
  if (!row) return;
  await env.FILES.delete(id);
  await env.DB.batch([
    env.DB.prepare("DELETE FROM uploads WHERE id = ?").bind(id),
    env.DB.prepare("UPDATE installs SET used_bytes = MAX(0, used_bytes - ?) WHERE id = ?").bind(row.size, accountID),
    ...forgetAccess(env, id),
    forgetItem(env, id),
    forgetText(env, id),
  ]);
}

// MARK: Passkeys

async function registerOptions(account: Account, env: Env, url: URL): Promise<Response> {
  const existing = await env.DB.prepare("SELECT id, transports FROM passkeys WHERE account_id = ?")
    .bind(account.id).all<{ id: string; transports: string }>();
  const options = await generateRegistrationOptions({
    rpName: "Glint Cloud",
    rpID: url.hostname,
    userID: new Uint8Array(new TextEncoder().encode(account.id)),
    userName: "Glint Cloud",
    userDisplayName: "Glint Cloud library",
    attestationType: "none",
    excludeCredentials: existing.results.map((p) => ({ id: p.id, transports: transports(p.transports) })),
    authenticatorSelection: { residentKey: "required", userVerification: "preferred" },
  });
  const id = await storeChallenge(env, options.challenge, account.id);
  return json({ challengeID: id, options });
}

async function registerVerify(request: Request, account: Account, env: Env, url: URL): Promise<Response> {
  const body = await request.json<{ challengeID?: string; response?: RegistrationResponseJSON }>().catch(() => ({}) as never);
  const challenge = await takeChallenge(env, body.challengeID, account.id);
  if (!challenge || !body.response) return json({ error: "expired", message: "That took too long. Please try again." }, 400);
  const result = await verifyRegistrationResponse({
    response: body.response, expectedChallenge: challenge, expectedOrigin: url.origin, expectedRPID: url.hostname,
  }).catch(() => null);
  if (!result?.verified || !result.registrationInfo) return json({ error: "invalid", message: "The passkey couldn't be checked." }, 400);
  const { credential } = result.registrationInfo;
  await env.DB.prepare("INSERT INTO passkeys (id, account_id, public_key, counter, transports, name, created_at) VALUES (?, ?, ?, ?, ?, ?, ?)")
    .bind(credential.id, account.id, isoBase64URL.fromBuffer(credential.publicKey), credential.counter,
      (credential.transports ?? []).join(","), deviceName(request, "browser"), now()).run();
  return json({ added: true });
}

async function loginOptions(env: Env, url: URL): Promise<Response> {
  const options = await generateAuthenticationOptions({ rpID: url.hostname, userVerification: "preferred" });
  const id = await storeChallenge(env, options.challenge, null);
  return json({ challengeID: id, options });
}

async function loginVerify(request: Request, env: Env, url: URL): Promise<Response> {
  const body = await request.json<{ challengeID?: string; response?: AuthenticationResponseJSON }>().catch(() => ({}) as never);
  const challenge = await takeChallenge(env, body.challengeID, null);
  if (!challenge || !body.response) return json({ error: "expired", message: "That took too long. Please try again." }, 400);
  const passkey = await env.DB.prepare("SELECT * FROM passkeys WHERE id = ?").bind(body.response.id)
    .first<{ id: string; account_id: string; public_key: string; counter: number; transports: string }>();
  if (!passkey) return json({ error: "unknown_passkey", message: "This passkey isn't known to Glint Cloud (it may have been removed)." }, 400);
  const result = await verifyAuthenticationResponse({
    response: body.response, expectedChallenge: challenge, expectedOrigin: url.origin, expectedRPID: url.hostname,
    credential: { id: passkey.id, publicKey: new Uint8Array(isoBase64URL.toBuffer(passkey.public_key)), counter: passkey.counter, transports: transports(passkey.transports) },
  }).catch(() => null);
  if (!result?.verified) return json({ error: "invalid", message: "The passkey couldn't be checked." }, 400);
  await env.DB.prepare("UPDATE passkeys SET counter = ?, last_used = ? WHERE id = ?")
    .bind(result.authenticationInfo.newCounter, now(), passkey.id).run();
  const response = await signIn(request, env, passkey.account_id);
  return json({ signedIn: true }, 200, { "Set-Cookie": response.headers.get("Set-Cookie")! });
}

async function storeChallenge(env: Env, challenge: string, accountID: string | null): Promise<string> {
  const id = randomString(20);
  await env.DB.batch([
    env.DB.prepare("DELETE FROM challenges WHERE expires_at < ?").bind(now()),
    env.DB.prepare("INSERT INTO challenges (id, challenge, account_id, expires_at) VALUES (?, ?, ?, ?)").bind(id, challenge, accountID, now() + 300),
  ]);
  return id;
}

/** The challenge, used up: a passkey answer counts once. */
async function takeChallenge(env: Env, id: string | undefined, accountID: string | null): Promise<string | null> {
  if (!id) return null;
  const row = await env.DB.prepare("DELETE FROM challenges WHERE id = ? AND expires_at > ? RETURNING challenge, account_id")
    .bind(id, now()).first<{ challenge: string; account_id: string | null }>();
  return row && row.account_id === accountID ? row.challenge : null;
}

function transports(list: string): AuthenticatorTransportFuture[] {
  return list ? (list.split(",") as AuthenticatorTransportFuture[]) : [];
}

// MARK: Helpers

/**
 * A form POST from another site is refused (the cookie's SameSite=Lax does most of this already). Browsers say where a
 * request comes from in Sec-Fetch-Site; requests without it (Glint, curl) carry no browser cookies to misuse.
 */
function sameOrigin(request: Request, url: URL): boolean {
  const site = request.headers.get("Sec-Fetch-Site");
  if (site) return site === "same-origin" || site === "none";
  const origin = request.headers.get("Origin");
  return origin === null || origin === url.origin;
}

export async function tooManyFailures(request: Request, env: Env): Promise<boolean> {
  const row = await env.DB.prepare("SELECT COUNT(*) AS n FROM failures WHERE ip_hash = ? AND created_at > ?")
    .bind(await ipHash(request, env), now() - 3600).first<{ n: number }>();
  return (row?.n ?? 0) >= 20;
}

export async function recordFailure(request: Request, env: Env): Promise<void> {
  await env.DB.batch([
    env.DB.prepare("DELETE FROM failures WHERE created_at < ?").bind(now() - 86_400),
    env.DB.prepare("INSERT INTO failures (ip_hash, created_at) VALUES (?, ?)").bind(await ipHash(request, env), now()),
  ]);
}

async function ipHash(request: Request, env: Env): Promise<string> {
  return sha256((request.headers.get("CF-Connecting-IP") ?? "local") + (env.IP_SALT ?? ""));
}

export function cookie(request: Request, name: string): string | null {
  for (const part of (request.headers.get("Cookie") ?? "").split(";")) {
    const [key, ...value] = part.trim().split("=");
    if (key === name) return value.join("=") || null;
  }
  return null;
}

/** Where to go after signing in: the library, or one of the account's files (a private link that asked to sign in). */
function safeNext(value: string | null): string {
  return value && /^(\/c)?\/[A-Za-z0-9]{10}$/.test(value) ? value : "/library";
}

function normalizeCode(code: string): string {
  return code.toUpperCase().replace(/[^A-Z0-9]/g, "");
}

function formatCode(code: string): string {
  return code.length === 8 ? `${code.slice(0, 4)}-${code.slice(4)}` : code;
}

function normalizeKey(key: string): string {
  return key.toUpperCase().replace(/[^A-Z0-9]/g, "");
}

function iso(seconds: number): string {
  return new Date(seconds * 1000).toISOString();
}
