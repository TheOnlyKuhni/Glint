// Glint Cloud (Beta): stores Glint captures in R2 and serves them as share links.
//
// The app registers once for an install token, then uploads files with it. Each install has a fixed storage
// quota; every upload expires after KEEP_DAYS. Share pages live at /<id>, the file itself at /<id>.<ext>.
//
// The service never leaves Cloudflare's free tier: Workers and D1 stop at their free limits on their own, and R2 (the
// only part that would bill) is capped here: total storage, and R2 writes and reads per calendar month.

import { accessAPI, accessOf, canView, claimInvite, forgetAccess, locked, setAccess, unlock, uploadTarget } from "./access";
import { collectionAPI, collectionRoutes, forgetItem } from "./collections";
import { accountAPI, authenticateMac, webRoutes } from "./accounts";
import { forgetText, searchFilter, setText } from "./search";
import { appScript, homePage, messagePage, reportPage, reportReasons, sharePage, termsPage } from "./pages";
import { clean, cleanName, decodeURIComponentSafe, html, int, json, megabytes, now, randomString, sha256 } from "./util";

export interface Env {
  FILES: R2Bucket;
  DB: D1Database;
  QUOTA_BYTES: string;
  MAX_FILE_BYTES: string;
  KEEP_DAYS: string;
  UPLOADS_PER_HOUR: string;
  REGISTRATIONS_PER_IP_PER_DAY: string;
  UPLOADS_ENABLED: string;
  STORAGE_LIMIT_BYTES: string;
  MONTHLY_WRITES_LIMIT: string;
  MONTHLY_READS_LIMIT: string;
  /** Secret: where reports and takedown requests go. */
  REPORT_EMAIL?: string;
  /** Optional secret mixed into stored IP hashes (`wrangler secret put IP_SALT`). */
  IP_SALT?: string;
  /** Secret: where pings go (an ntfy.sh topic URL, or a Discord webhook): space requests and reports. */
  NOTIFY_URL?: string;
  /** Secret: authorizes /admin requests (the Take Down buttons in report pings). */
  ADMIN_TOKEN?: string;
}

export interface Install {
  id: string;
  quota_bytes: number;
  used_bytes: number;
  disabled: number;
}

export interface Upload {
  id: string;
  install_id: string;
  name: string;
  content_type: string;
  size: number;
  created_at: number;
  expires_at: number;
  views: number;
  blocked: number;
  /** Pixels per point of the screen it was captured on (2 on Retina), so pages show it at its real size. */
  scale: number;
}

/** What may be uploaded: Glint's own output formats only. Nothing a browser would run (HTML, SVG) is accepted. */
export const types: Record<string, string> = {
  png: "image/png",
  jpg: "image/jpeg",
  jpeg: "image/jpeg",
  heic: "image/heic",
  tiff: "image/tiff",
  gif: "image/gif",
  mp4: "video/mp4",
  mov: "video/quicktime",
  m4v: "video/mp4",
};

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    try {
      return await route(request, env);
    } catch (error) {
      console.error(error);
      return json({ error: "server_error", message: "Something went wrong on the server. Please try again." }, 500);
    }
  },

  async scheduled(_controller: ScheduledController, env: Env): Promise<void> {
    await sweepExpired(env);
  },
} satisfies ExportedHandler<Env>;

async function route(request: Request, env: Env): Promise<Response> {
  const url = new URL(request.url);
  const path = url.pathname;
  const method = request.method;

  if (path.startsWith("/v1/")) {
    if (method === "POST" && path === "/v1/register") return register(request, env);
    const install = await authenticateMac(request, env);
    if (!install) return json({ error: "unauthorized", message: "This Mac isn't registered with Glint Cloud." }, 401);
    // The file itself for its owner's Glint (thumbnails in the library window), whatever its access.
    const own = path.match(/^\/v1\/uploads\/([A-Za-z0-9]{10})\/file$/);
    if (own && (method === "GET" || method === "HEAD")) {
      const row = await liveUpload(env, own[1]);
      if (!row || row.install_id !== install.id) return json({ error: "not_found", message: "This upload doesn't exist any more." }, 404);
      return serveFile(request, row, env, false, false);
    }
    const account = await accountAPI(request, install, env, url) ?? await accessAPI(request, install, env, url)
      ?? await collectionAPI(request, install, env, url);
    if (account) return account;
    if (method === "GET" && path === "/v1/usage") return usage(install, env);
    if (method === "POST" && path === "/v1/uploads") return upload(request, install, env, url.origin);
    if (method === "DELETE" && path === "/v1/uploads") return deleteAll(install, env);
    if (method === "POST" && path === "/v1/space-request") return requestSpace(request, install, env);
    if (method === "GET" && path === "/v1/uploads") return listUploads(install, env, url.origin, url.searchParams.get("q"));
    const text = path.match(/^\/v1\/uploads\/([A-Za-z0-9]{10})\/text$/);
    if (method === "PUT" && text) return setText(request, install, env, text[1]);
    const match = path.match(/^\/v1\/uploads\/([A-Za-z0-9]{10})$/);
    if (method === "DELETE" && match) return deleteOne(match[1], install, env);
    return json({ error: "not_found", message: "Unknown request." }, 404);
  }

  const takedown = path.match(/^\/admin\/takedown\/([A-Za-z0-9]{10})$/);
  if (method === "POST" && takedown) return takeDown(request, takedown[1], env, url.searchParams.has("block"));

  const reportMatch = path.match(/^\/([A-Za-z0-9]{10})\/report$/);
  if (reportMatch && (method === "GET" || method === "POST")) return report(request, reportMatch[1], env, url.origin);

  // Password form and invite links of files that aren't public.
  const gate = path.match(/^\/([A-Za-z0-9]{10})\/(unlock|invite\/([A-Za-z0-9]{24}))$/);
  if (gate) {
    const row = await liveUpload(env, gate[1]);
    if (!row) return html(messagePage("Link expired", "This file was deleted or has expired."), 410);
    if (gate[2] === "unlock" && method === "POST") return unlock(request, env, uploadTarget(row), await accessOf(env, row.id));
    if (gate[3] && method === "GET") return claimInvite(request, env, uploadTarget(row), gate[3]);
    return new Response("Method not allowed", { status: 405 });
  }

  const collection = await collectionRoutes(request, env, url);
  if (collection) return collection;
  const web = await webRoutes(request, env, url);
  if (web) return web;

  if (method !== "GET" && method !== "HEAD") return new Response("Method not allowed", { status: 405 });
  if (path === "/") return html(homePage());
  if (path === "/app.js") {
    return new Response(appScript, { headers: { "Content-Type": "text/javascript; charset=utf-8", "Cache-Control": "public, max-age=300" } });
  }
  if (path === "/terms") return html(termsPage(env));

  // /<id> = share page, /<id>.<ext> = the file.
  const [, id, ext] = path.match(/^\/([A-Za-z0-9]{10})(?:\.([a-z0-9]{2,4}))?$/) ?? [];
  if (!id) return html(messagePage("Not found", "There's nothing at this address."), 404);
  const row = await env.DB.prepare("SELECT * FROM uploads WHERE id = ?").bind(id).first<Upload>();
  if (!row || row.expires_at <= now()) {
    return html(messagePage("Link expired", "This file was deleted or has expired."), 410);
  }
  if (row.blocked) return html(messagePage("Removed", "This file was removed for violating the Glint Cloud terms."), 451);
  const access = await accessOf(env, id);
  if (!(await canView(request, env, uploadTarget(row), access))) {
    return ext ? new Response("This file isn't public.", { status: 403, headers: { "Cache-Control": "no-store" } }) : locked(uploadTarget(row), access);
  }
  const isPublic = access.visibility === "public";
  if (ext) return serveFile(request, row, env, url.searchParams.has("download"), isPublic);
  if (method === "GET") {
    await env.DB.prepare("UPDATE uploads SET views = views + 1 WHERE id = ?").bind(id).run();
  }
  return html(sharePage(row, url.origin, isPublic), 200, { "Cache-Control": "no-store" });
}

/** An upload that can still be seen (not expired, not taken down). */
async function liveUpload(env: Env, id: string): Promise<Upload | null> {
  const row = await env.DB.prepare("SELECT * FROM uploads WHERE id = ?").bind(id).first<Upload>();
  return row && !row.blocked && row.expires_at > now() ? row : null;
}

// MARK: App API

/** Hands out a new install token. Only its hash is kept. */
async function register(request: Request, env: Env): Promise<Response> {
  const ipHash = await sha256((request.headers.get("CF-Connecting-IP") ?? "local") + (env.IP_SALT ?? ""));
  const recent = await env.DB.prepare("SELECT COUNT(*) AS n FROM installs WHERE ip_hash = ? AND created_at > ?")
    .bind(ipHash, now() - 86_400).first<{ n: number }>();
  if ((recent?.n ?? 0) >= int(env.REGISTRATIONS_PER_IP_PER_DAY)) {
    return json({ error: "rate_limited", message: "Too many new registrations from this network today. Try again tomorrow." }, 429);
  }
  const token = "gc_" + randomString(40);
  const id = randomString(16);
  await env.DB.prepare("INSERT INTO installs (id, token_hash, ip_hash, created_at, quota_bytes) VALUES (?, ?, ?, ?, ?)")
    .bind(id, await sha256(token), ipHash, now(), int(env.QUOTA_BYTES)).run();
  return json({ token, quota: int(env.QUOTA_BYTES), keepDays: int(env.KEEP_DAYS) }, 201);
}

async function usage(install: Install, env: Env): Promise<Response> {
  const stats = await env.DB.prepare("SELECT COUNT(*) AS n, COALESCE(MAX(size), 0) AS largest FROM uploads WHERE install_id = ?")
    .bind(install.id).first<{ n: number; largest: number }>();
  const asked = await env.DB.prepare("SELECT MAX(created_at) AS at FROM space_requests WHERE install_id = ?")
    .bind(install.id).first<{ at: number | null }>();
  return json({
    used: install.used_bytes,
    quota: install.quota_bytes,
    uploads: stats?.n ?? 0,
    largestUpload: stats?.largest ?? 0,
    spaceRequestedAt: asked?.at ? new Date(asked.at * 1000).toISOString() : null,
    maxFileSize: int(env.MAX_FILE_BYTES),
    keepDays: int(env.KEEP_DAYS),
    uploadsEnabled: env.UPLOADS_ENABLED === "true" && !install.disabled,
  });
}

/**
 * Stores the request body. Headers: `Content-Length` (required), `X-Glint-Filename` (percent-encoded file name; its
 * extension picks the type), `X-Glint-Scale` (optional: 2 for a Retina screenshot), `X-Glint-Visibility` (optional: "private", or "password" with `X-Glint-Password`). The quota is reserved before the file is written and given back if writing fails.
 */
async function upload(request: Request, install: Install, env: Env, origin: string): Promise<Response> {
  if (env.UPLOADS_ENABLED !== "true") {
    return json({ error: "uploads_paused", message: "Glint Cloud isn't taking new uploads right now. Existing links still work." }, 503);
  }
  if (install.disabled) return json({ error: "disabled", message: "Uploads from this Mac have been turned off." }, 403);

  const name = cleanName(decodeURIComponentSafe(request.headers.get("X-Glint-Filename") ?? ""));
  const ext = name.split(".").pop()?.toLowerCase() ?? "";
  const contentType = types[ext];
  if (!name || !contentType) return json({ error: "unsupported_type", message: "Only screenshots, GIFs and videos can be uploaded." }, 415);

  const scale = Math.min(3, Math.max(1, Number.parseInt(request.headers.get("X-Glint-Scale") ?? "1", 10) || 1));
  const size = Number(request.headers.get("Content-Length"));
  if (!Number.isSafeInteger(size) || size <= 0 || !request.body) {
    return json({ error: "length_required", message: "The upload had no size." }, 411);
  }
  const maxFile = int(env.MAX_FILE_BYTES);
  if (size > maxFile) {
    return json({ error: "file_too_large", message: `Files can be up to ${megabytes(maxFile)} in the beta.`, maxFileSize: maxFile }, 413);
  }

  const lastHour = await env.DB.prepare("SELECT COUNT(*) AS n FROM uploads WHERE install_id = ? AND created_at > ?")
    .bind(install.id, now() - 3600).first<{ n: number }>();
  if ((lastHour?.n ?? 0) >= int(env.UPLOADS_PER_HOUR)) {
    return json({ error: "rate_limited", message: "That's a lot of uploads in one hour. Please wait a little." }, 429);
  }

  // The whole service stays inside R2's free storage.
  const total = await env.DB.prepare("SELECT COALESCE(SUM(used_bytes), 0) AS bytes FROM installs").first<{ bytes: number }>();
  if ((total?.bytes ?? 0) + size > int(env.STORAGE_LIMIT_BYTES)) {
    return json({ error: "service_full", message: "Glint Cloud is full right now. Please try again in a few days, when older uploads have expired." }, 507);
  }
  // Reserve the space in one statement, so two uploads at once can't both squeeze past the quota.
  const reserved = await env.DB.prepare(
    "UPDATE installs SET used_bytes = used_bytes + ?1 WHERE id = ?2 AND used_bytes + ?1 <= quota_bytes",
  ).bind(size, install.id).run();
  if (!reserved.meta.changes) {
    return json({
      error: "quota_exceeded",
      message: `This file doesn't fit in your Glint Cloud storage (${megabytes(install.used_bytes)} of ${megabytes(install.quota_bytes)} used). Delete some uploads, wait until older ones expire, or request more space in Settings › Cloud.`,
      used: install.used_bytes,
      quota: install.quota_bytes,
    }, 413);
  }

  if ((await meter(env, "writes")) > int(env.MONTHLY_WRITES_LIMIT)) {
    await refund(env, install.id, size);
    return json({ error: "monthly_limit", message: "Glint Cloud reached its upload limit for this month. Uploads work again on the 1st." }, 503);
  }

  const id = randomString(10);
  const created = now();
  const expires = created + int(env.KEEP_DAYS) * 86_400;
  try {
    const object = await env.FILES.put(id, request.body, {
      httpMetadata: { contentType },
      customMetadata: { install: install.id, name },
    });
    if (object.size !== size) throw new Error(`size mismatch: ${object.size} vs ${size}`);
    await env.DB.prepare(
      "INSERT INTO uploads (id, install_id, name, content_type, size, created_at, expires_at, scale) VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
    ).bind(id, install.id, name, contentType, size, created, expires, scale).run();
  } catch (error) {
    console.error("upload failed", error);
    await env.FILES.delete(id);
    await refund(env, install.id, size);
    return json({ error: "upload_failed", message: "The upload didn't finish. Please try again." }, 500);
  }

  // Who can see new uploads (Glint's setting): X-Glint-Visibility "private", or "password" with X-Glint-Password
  // (percent-encoded). A password that isn't usable makes the upload private rather than public.
  let visibility = request.headers.get("X-Glint-Visibility") === "password" ? "password"
    : request.headers.get("X-Glint-Visibility") === "private" ? "private" : "public";
  if (visibility === "password") {
    const password = decodeURIComponentSafe(request.headers.get("X-Glint-Password") ?? "");
    if (await setAccess(env, id, "password", password || undefined)) visibility = "private";
  }
  if (visibility === "private") await setAccess(env, id, "private");

  return json({
    id,
    visibility,
    url: `${origin}/${id}`,
    fileURL: `${origin}/${id}.${ext}`,
    expiresAt: new Date(expires * 1000).toISOString(),
    size,
    used: install.used_bytes + size,
    quota: install.quota_bytes,
  }, 201);
}

/**
 * "Request More Space": recorded, and pinged to the owner (NOTIFY_URL). Body: `{"message": "…"}` (optional). Once a day
 * per install. The owner raises a quota with `UPDATE installs SET quota_bytes = … WHERE id = '…'`.
 */
async function requestSpace(request: Request, install: Install, env: Env): Promise<Response> {
  const last = await env.DB.prepare("SELECT MAX(created_at) AS at FROM space_requests WHERE install_id = ?")
    .bind(install.id).first<{ at: number | null }>();
  if (last?.at && last.at > now() - 86_400) {
    return json({ error: "already_requested", message: "You already asked for more space today. It shows here once it's granted." }, 429);
  }
  const body = await request.json<{ message?: unknown }>().catch(() => ({ message: undefined }));
  const message = typeof body.message === "string" ? body.message.replace(/[\u0000-\u001f\u007f]+/g, " ").trim().slice(0, 1000) : "";
  await env.DB.prepare("INSERT INTO space_requests (install_id, created_at, message, used_bytes, quota_bytes) VALUES (?, ?, ?, ?, ?)")
    .bind(install.id, now(), message, install.used_bytes, install.quota_bytes).run();

  const count = await env.DB.prepare("SELECT COUNT(*) AS n FROM uploads WHERE install_id = ?").bind(install.id).first<{ n: number }>();
  const text = [
    `Install ${install.id} uses ${megabytes(install.used_bytes)} of ${megabytes(install.quota_bytes)} (${count?.n ?? 0} uploads).`,
    message ? `Message: ${message}` : "No message.",
    `Raise it: UPDATE installs SET quota_bytes = ${install.quota_bytes * 2} WHERE id = '${install.id}'`,
  ].join("\n");
  await notify(env, "Glint Cloud: more space requested", text);
  return json({ requested: true }, 201);
}

/** A push to the owner. ntfy.sh topics take plain text; Discord webhooks take JSON. Failures are only logged. */
async function notify(env: Env, title: string, text: string, extra: { priority?: number; actions?: string } = {}): Promise<void> {
  if (!env.NOTIFY_URL) return;
  try {
    const discord = env.NOTIFY_URL.includes("discord.com/api/webhooks");
    const headers: Record<string, string> = { Title: title, Tags: "cloud" };
    if (extra.priority) headers.Priority = String(extra.priority);
    if (extra.actions) headers.Actions = extra.actions;
    const response = await fetch(env.NOTIFY_URL, discord
      ? { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ content: `**${title}**\n${text}` }) }
      : { method: "POST", headers, body: text });
    if (!response.ok) console.error("notify failed", response.status);
  } catch (error) {
    console.error("notify failed", error);
  }
}

/** This Mac's uploads, newest first (Settings › Cloud › Uploads). */
async function listUploads(install: Install, env: Env, origin: string, query: string | null): Promise<Response> {
  // `q`: only uploads whose name or text has every word.
  const search = searchFilter(query);
  const { results } = await env.DB.prepare(
    `SELECT u.id, u.name, u.size, u.created_at, u.expires_at, u.views, COALESCE(a.visibility, 'public') AS visibility
     FROM uploads u LEFT JOIN upload_access a ON a.upload_id = u.id LEFT JOIN upload_text t ON t.upload_id = u.id
     WHERE u.install_id = ? AND u.blocked = 0${search.sql} ORDER BY u.created_at DESC LIMIT 500`,
  ).bind(install.id, ...search.binds).all<Pick<Upload, "id" | "name" | "size" | "created_at" | "expires_at" | "views"> & { visibility: string }>();
  return json({
    // Tells Glint the list was searched (an older Worker ignored `q` and listed everything).
    ...(query ? { searched: true } : {}),
    uploads: results.map((r) => ({
      id: r.id,
      name: r.name,
      size: r.size,
      url: `${origin}/${r.id}`,
      fileURL: `${origin}/${r.id}.${r.name.split(".").pop()!.toLowerCase()}`,
      createdAt: new Date(r.created_at * 1000).toISOString(),
      expiresAt: new Date(r.expires_at * 1000).toISOString(),
      views: r.views,
      visibility: r.visibility,
    })),
  });
}

// MARK: Reports

/**
 * The Report link on share pages: a form (GET) that's sent here (POST). Reports are stored and pinged to the owner
 * with Take Down buttons. A few per network per day.
 */
async function report(request: Request, id: string, env: Env, origin: string): Promise<Response> {
  const row = await env.DB.prepare("SELECT * FROM uploads WHERE id = ?").bind(id).first<Upload>();
  if (!row || row.blocked || row.expires_at <= now()) {
    return html(messagePage("Nothing to report", "This file was already removed or has expired."), 410);
  }
  const access = await accessOf(env, id);
  if (!(await canView(request, env, uploadTarget(row), access))) return locked(uploadTarget(row), access);
  if (request.method === "GET") return html(reportPage(row, origin));

  const form = await request.formData().catch(() => null);
  const reason = String(form?.get("reason") ?? "");
  if (!(reason in reportReasons)) return html(reportPage(row, origin, "Please choose a reason."), 400);
  const details = clean(String(form?.get("details") ?? ""), 2000);
  const contact = clean(String(form?.get("contact") ?? ""), 200);

  const ipHash = await sha256((request.headers.get("CF-Connecting-IP") ?? "local") + (env.IP_SALT ?? ""));
  const recent = await env.DB.prepare("SELECT COUNT(*) AS n FROM reports WHERE ip_hash = ? AND created_at > ?")
    .bind(ipHash, now() - 86_400).first<{ n: number }>();
  if ((recent?.n ?? 0) >= 10) {
    return html(messagePage("Too many reports", "This network sent many reports today. Please try again tomorrow."), 429);
  }
  await env.DB.prepare("INSERT INTO reports (upload_id, created_at, reason, details, contact, ip_hash) VALUES (?, ?, ?, ?, ?, ?)")
    .bind(id, now(), reason, details, contact, ipHash).run();

  const auth = env.ADMIN_TOKEN ? `headers.Authorization=Bearer ${env.ADMIN_TOKEN}` : "";
  const actions = [
    `view, Open, ${origin}/${id}`,
    auth && `http, Take down, ${origin}/admin/takedown/${id}, method=POST, ${auth}, clear=true`,
    auth && `http, Take down + block Mac, ${origin}/admin/takedown/${id}?block, method=POST, ${auth}, clear=true`,
  ].filter(Boolean).join("; ");
  await notify(env, `Glint Cloud report: ${reportReasons[reason]}`, [
    `${origin}/${id} (${row.name}, ${megabytes(row.size)}, ${row.views} views)`,
    details ? `Details: ${details}` : "No details.",
    contact ? `Contact: ${contact}` : "No contact given.",
  ].join("\n"), { priority: reason === "csam" ? 5 : 4, actions });

  return html(messagePage("Thank you", "Your report was sent. We look at every report and remove files that break the rules."));
}

/** Owner only: removes a file for good (its link shows "removed"), optionally stopping its Mac from uploading. */
async function takeDown(request: Request, id: string, env: Env, block: boolean): Promise<Response> {
  if (!env.ADMIN_TOKEN || request.headers.get("Authorization") !== `Bearer ${env.ADMIN_TOKEN}`) {
    return new Response("Unauthorized", { status: 401 });
  }
  const row = await env.DB.prepare("SELECT id, install_id, size, blocked FROM uploads WHERE id = ?")
    .bind(id).first<Pick<Upload, "id" | "install_id" | "size" | "blocked">>();
  if (!row) return new Response("No such upload", { status: 404 });
  await env.FILES.delete(id);
  const statements = [
    env.DB.prepare("UPDATE uploads SET blocked = 1 WHERE id = ?").bind(id),
    env.DB.prepare("UPDATE installs SET used_bytes = MAX(0, used_bytes - ?) WHERE id = ?").bind(row.blocked ? 0 : row.size, row.install_id),
  ];
  if (block) statements.push(env.DB.prepare("UPDATE installs SET disabled = 1 WHERE id = ?").bind(row.install_id));
  await env.DB.batch(statements);
  return new Response(block ? `Took down ${id} and blocked its Mac.` : `Took down ${id}.`);
}

async function deleteOne(id: string, install: Install, env: Env): Promise<Response> {
  const row = await env.DB.prepare("SELECT id, install_id, size FROM uploads WHERE id = ? AND install_id = ?")
    .bind(id, install.id).first<Pick<Upload, "id" | "install_id" | "size">>();
  // Already gone (expired, or deleted from another place) counts as done.
  if (row) await remove(env, [row]);
  return json({ deleted: row ? 1 : 0 });
}

async function deleteAll(install: Install, env: Env): Promise<Response> {
  let deleted = 0;
  for (;;) {
    const { results } = await env.DB.prepare("SELECT id, install_id, size FROM uploads WHERE install_id = ? LIMIT 500")
      .bind(install.id).all<Pick<Upload, "id" | "install_id" | "size">>();
    if (!results.length) break;
    await remove(env, results);
    deleted += results.length;
  }
  // Whatever got out of step (a crash between steps) is reset: nothing is stored any more.
  await env.DB.prepare("UPDATE installs SET used_bytes = 0 WHERE id = ?").bind(install.id).run();
  return json({ deleted });
}

// MARK: Serving files

/** The file itself, with range requests (video seeking) and conditional requests. */
export async function serveFile(request: Request, row: Upload, env: Env, download: boolean, isPublic: boolean): Promise<Response> {
  if ((await meter(env, "reads")) > int(env.MONTHLY_READS_LIMIT)) {
    return new Response("Glint Cloud reached its limit for this month. This file can be seen again on the 1st.", { status: 503 });
  }
  const headers = new Headers({
    "Accept-Ranges": "bytes",
    // Files that aren't public are never kept by shared caches.
    "Cache-Control": isPublic ? "public, max-age=600" : "private, no-store",
    "X-Content-Type-Options": "nosniff",
    "Content-Security-Policy": "default-src 'none'; sandbox",
    "Content-Disposition": `${download ? "attachment" : "inline"}; filename*=UTF-8''${encodeURIComponent(row.name)}`,
  });
  if (request.method === "HEAD") {
    const head = await env.FILES.head(row.id);
    if (!head) return new Response(null, { status: 404 });
    headers.set("Content-Type", row.content_type);
    headers.set("Content-Length", String(head.size));
    headers.set("ETag", head.httpEtag);
    return new Response(null, { headers });
  }

  const object = await env.FILES.get(row.id, { range: request.headers, onlyIf: request.headers });
  if (!object) return new Response("Not found", { status: 404 });
  headers.set("Content-Type", row.content_type);
  headers.set("ETag", object.httpEtag);
  if (!("body" in object)) return new Response(null, { status: 304, headers });

  const range = object.range as { offset?: number; length?: number; suffix?: number } | undefined;
  if (range && request.headers.has("Range")) {
    const start = range.suffix !== undefined ? object.size - range.suffix : (range.offset ?? 0);
    const length = range.suffix ?? range.length ?? object.size - start;
    headers.set("Content-Range", `bytes ${start}-${start + length - 1}/${object.size}`);
    headers.set("Content-Length", String(length));
    return new Response(object.body, { status: 206, headers });
  }
  headers.set("Content-Length", String(object.size));
  return new Response(object.body, { headers });
}

// MARK: Clean-up

/** Deletes expired uploads and gives their space back. Runs daily from the cron trigger. */
export async function sweepExpired(env: Env): Promise<number> {
  let swept = 0;
  for (let round = 0; round < 20; round++) {
    const { results } = await env.DB.prepare("SELECT id, install_id, size FROM uploads WHERE expires_at <= ? LIMIT 500")
      .bind(now()).all<Pick<Upload, "id" | "install_id" | "size">>();
    if (!results.length) break;
    await remove(env, results);
    swept += results.length;
  }
  return swept;
}

/** Deletes files and their rows, and gives their space back to their installs. */
async function remove(env: Env, rows: Pick<Upload, "id" | "install_id" | "size">[]): Promise<void> {
  await env.FILES.delete(rows.map((r) => r.id));
  await env.DB.batch(rows.flatMap((r) => [
    env.DB.prepare("DELETE FROM uploads WHERE id = ?").bind(r.id),
    env.DB.prepare("UPDATE installs SET used_bytes = MAX(0, used_bytes - ?) WHERE id = ?").bind(r.size, r.install_id),
    ...forgetAccess(env, r.id),
    forgetItem(env, r.id),
    forgetText(env, r.id),
  ]));
}

/**
 * Counts one R2 operation of this calendar month (writes = Class A, reads = Class B) and returns the month's total.
 * If D1 can't count (it's at its own free limit), the operation is refused rather than risking R2 charges.
 */
async function meter(env: Env, kind: "writes" | "reads"): Promise<number> {
  const month = new Date().toISOString().slice(0, 7);
  const row = await env.DB.prepare(
    `INSERT INTO meter (month, ${kind}) VALUES (?, 1) ON CONFLICT (month) DO UPDATE SET ${kind} = ${kind} + 1 RETURNING ${kind} AS n`,
  ).bind(month).first<{ n: number }>().catch(() => null);
  return row?.n ?? Number.POSITIVE_INFINITY;
}

async function refund(env: Env, installID: string, size: number): Promise<void> {
  await env.DB.prepare("UPDATE installs SET used_bytes = MAX(0, used_bytes - ?) WHERE id = ?").bind(size, installID).run();
}
