// Collections: several uploads behind one link ("Bug report: login flow").
//
// A collection has its own "who can see" (the same four choices as an upload). Whoever can see the collection sees its
// files through it, at /c/<id>/<upload>, whatever each file's own setting is. Files leave a collection when they
// expire or are deleted; the collection stays (empty) until it's deleted.

import { accessOf, canView, claimInvite, collectionTarget, forgetAccess, locked, setAccess, unlock } from "./access";
import { authenticateBrowser, type Account } from "./accounts";
import { serveFile, type Env, type Upload } from "./index";
import { collectionItemPage, collectionPage, messagePage } from "./pages";
import { clean, html, json, now, randomString, redirect } from "./util";

export interface Collection {
  id: string;
  account_id: string;
  name: string;
  created_at: number;
  views: number;
}

const maxItems = 200;

// MARK: Viewing (/c/…)

export async function collectionRoutes(request: Request, env: Env, url: URL): Promise<Response | null> {
  const match = url.pathname.match(/^\/c\/([A-Za-z0-9]{10})(?:\/(unlock|invite\/([A-Za-z0-9]{24})|([A-Za-z0-9]{10})(?:\.([a-z0-9]{2,4}))?))?$/);
  if (!match) return null;
  const [, id, sub, inviteToken, itemID, ext] = match;
  const method = request.method;
  const collection = await env.DB.prepare("SELECT * FROM collections WHERE id = ?").bind(id).first<Collection>();
  if (!collection) return html(messagePage("Not found", "This collection was deleted."), 404);
  const target = collectionTarget(collection);
  const access = await accessOf(env, target.key);

  if (sub === "unlock" && method === "POST") return unlock(request, env, target, access);
  if (inviteToken && method === "GET") return claimInvite(request, env, target, inviteToken);
  if (method !== "GET" && method !== "HEAD") return new Response("Method not allowed", { status: 405 });
  if (!(await canView(request, env, target, access))) {
    return ext ? new Response("This collection isn't public.", { status: 403 }) : locked(target, access);
  }
  const isPublic = access.visibility === "public";
  const owner = (await authenticateBrowser(request, env))?.id === collection.account_id;
  const items = await liveItems(env, id);

  if (itemID) {
    const index = items.findIndex((u) => u.id === itemID);
    if (index < 0) return html(messagePage("Not in this collection", "This file was removed from the collection or has expired."), 410);
    if (ext) return serveFile(request, items[index], env, url.searchParams.has("download"), isPublic);
    return html(collectionItemPage(collection, items[index], items[index - 1] ?? null, items[index + 1] ?? null, url.origin, isPublic),
      200, { "Cache-Control": "no-store" });
  }
  if (method === "GET" && !owner) await env.DB.prepare("UPDATE collections SET views = views + 1 WHERE id = ?").bind(id).run();
  return html(collectionPage(collection, items, url.origin, isPublic, owner ? access.visibility : null, url.searchParams.get("problem") ?? ""),
    200, { "Cache-Control": "no-store" }, owner);
}

/** The collection's files that can still be seen, in the order they were added. */
async function liveItems(env: Env, collectionID: string): Promise<Upload[]> {
  const { results } = await env.DB.prepare(
    `SELECT u.* FROM collection_items i JOIN uploads u ON u.id = i.upload_id
     WHERE i.collection_id = ? AND u.blocked = 0 AND u.expires_at > ? ORDER BY i.added_at, u.created_at`,
  ).bind(collectionID, now()).all<Upload>();
  return results;
}

// MARK: Managing (Glint's API and the library)

/** /v1/collections… for Glint. */
export async function collectionAPI(request: Request, account: Account, env: Env, url: URL): Promise<Response | null> {
  const path = url.pathname;
  const method = request.method;
  if (path === "/v1/collections" && method === "GET") return json({ collections: await listCollections(env, account.id, url.origin) });
  if (path === "/v1/collections" && method === "POST") {
    const body = await request.json<{ name?: string; uploadIDs?: string[] }>().catch(() => ({}) as never);
    const id = await createCollection(env, account.id, body.name ?? "", body.uploadIDs ?? []);
    return json(await describe(env, account.id, id, url.origin), 201);
  }
  const match = path.match(/^\/v1\/collections\/([A-Za-z0-9]{10})(?:\/items(?:\/([A-Za-z0-9]{10}))?)?$/);
  if (!match) return null;
  const [, id, itemID] = match;
  const owned = await env.DB.prepare("SELECT id FROM collections WHERE id = ? AND account_id = ?").bind(id, account.id).first();
  if (!owned) return json({ error: "not_found", message: "This collection was deleted." }, 404);
  const isItems = path.includes("/items");

  if (!isItems && method === "GET") return json(await describe(env, account.id, id, url.origin));
  if (!isItems && method === "PUT") {
    const body = await request.json<{ name?: string }>().catch(() => ({}) as never);
    await rename(env, id, body.name ?? "");
    return json(await describe(env, account.id, id, url.origin));
  }
  if (!isItems && method === "DELETE") {
    await deleteCollection(env, id);
    return json({ deleted: true });
  }
  if (isItems && !itemID && method === "POST") {
    const body = await request.json<{ uploadIDs?: string[] }>().catch(() => ({}) as never);
    const problem = await addItems(env, account.id, id, body.uploadIDs ?? []);
    return problem ? json({ error: "too_many", message: problem }, 400) : json(await describe(env, account.id, id, url.origin));
  }
  if (isItems && itemID && method === "DELETE") {
    await env.DB.prepare("DELETE FROM collection_items WHERE collection_id = ? AND upload_id = ?").bind(id, itemID).run();
    return json(await describe(env, account.id, id, url.origin));
  }
  return json({ error: "not_found", message: "Unknown request." }, 404);
}

/** The library's forms: /library/collect (selected uploads into a new or existing collection) and /library/collections/<id>/…. */
export async function collectionLibraryRoutes(request: Request, account: Account, env: Env, url: URL): Promise<Response | null> {
  const path = url.pathname;
  const match = path.match(/^\/library\/collections\/([A-Za-z0-9]{10})\/(access|rename|delete|remove\/([A-Za-z0-9]{10}))$/);
  // The form is read only for this handler's own paths: a body can be read once.
  if (request.method !== "POST" || (path !== "/library/collect" && !match)) return null;
  const form = await request.formData().catch(() => null);
  if (path === "/library/collect") {
    const uploads = (form?.getAll("upload") ?? []).map(String);
    const chosen = String(form?.get("collection") ?? "new");
    let id = chosen;
    if (chosen === "new") {
      id = await createCollection(env, account.id, String(form?.get("name") ?? ""), uploads);
    } else {
      const owned = await env.DB.prepare("SELECT id FROM collections WHERE id = ? AND account_id = ?").bind(chosen, account.id).first();
      if (!owned) return redirect("/library");
      const problem = await addItems(env, account.id, chosen, uploads);
      if (problem) return redirect(`/library?problem=${encodeURIComponent(problem)}`);
    }
    return redirect(`/c/${id}`);
  }
  if (!match) return null;
  const [, id, action, itemID] = match;
  const collection = await env.DB.prepare("SELECT * FROM collections WHERE id = ? AND account_id = ?").bind(id, account.id).first<Collection>();
  if (!collection) return redirect("/library");
  if (action === "access") {
    const problem = await setAccess(env, collectionTarget(collection).key, String(form?.get("visibility") ?? ""),
      String(form?.get("password") ?? "") || undefined);
    // Changed from the library's collection card: back to the library.
    const back = form?.get("return") === "library" ? "/library" : `/c/${id}`;
    return redirect(problem ? `${back}?problem=${encodeURIComponent(problem)}` : `${back}${back === "/library" ? "#collections" : ""}`);
  }
  if (action === "rename") {
    await rename(env, id, String(form?.get("name") ?? ""));
    return redirect(`/c/${id}`);
  }
  if (action === "delete") {
    await deleteCollection(env, id);
    return redirect("/library#collections");
  }
  if (itemID) {
    await env.DB.prepare("DELETE FROM collection_items WHERE collection_id = ? AND upload_id = ?").bind(id, itemID).run();
    return redirect(`/c/${id}`);
  }
  return null;
}

export async function listCollections(env: Env, accountID: string, origin: string) {
  const { results } = await env.DB.prepare(
    `SELECT c.*, COALESCE(a.visibility, 'public') AS visibility,
       COUNT(u.id) AS count, COALESCE(SUM(u.size), 0) AS size, MAX(COALESCE(MAX(i.added_at), c.created_at), c.created_at) AS updated
     FROM collections c
       LEFT JOIN upload_access a ON a.upload_id = 'c:' || c.id
       LEFT JOIN collection_items i ON i.collection_id = c.id
       LEFT JOIN uploads u ON u.id = i.upload_id AND u.blocked = 0 AND u.expires_at > ?1
     WHERE c.account_id = ?2 GROUP BY c.id ORDER BY updated DESC`,
  ).bind(now(), accountID).all<Collection & { visibility: string; count: number; size: number; updated: number }>();
  return results.map((c) => ({
    id: c.id,
    name: c.name,
    url: `${origin}/c/${c.id}`,
    count: c.count,
    size: c.size,
    views: c.views,
    visibility: c.visibility,
    createdAt: new Date(c.created_at * 1000).toISOString(),
    updatedAt: new Date(c.updated * 1000).toISOString(),
  }));
}

async function describe(env: Env, accountID: string, id: string, origin: string) {
  const all = await listCollections(env, accountID, origin);
  const collection = all.find((c) => c.id === id);
  const items = await liveItems(env, id);
  return { ...collection, uploadIDs: items.map((u) => u.id) };
}

async function createCollection(env: Env, accountID: string, name: string, uploadIDs: string[]): Promise<string> {
  const id = randomString(10);
  const title = clean(name, 80) || `Collection ${new Date().toLocaleDateString("en-GB", { day: "numeric", month: "short" })}`;
  await env.DB.prepare("INSERT INTO collections (id, account_id, name, created_at, views) VALUES (?, ?, ?, ?, 0)")
    .bind(id, accountID, title, now()).run();
  await addItems(env, accountID, id, uploadIDs);
  return id;
}

/** Adds the account's own uploads (others are ignored), up to 200 per collection. */
async function addItems(env: Env, accountID: string, collectionID: string, uploadIDs: string[]): Promise<string | null> {
  const ids = [...new Set(uploadIDs.filter((u) => /^[A-Za-z0-9]{10}$/.test(u)))];
  if (!ids.length) return null;
  const count = await env.DB.prepare("SELECT COUNT(*) AS n FROM collection_items WHERE collection_id = ?").bind(collectionID).first<{ n: number }>();
  if ((count?.n ?? 0) + ids.length > maxItems) return `A collection can hold up to ${maxItems} files.`;
  const added = now();
  await env.DB.batch(ids.map((u, index) => env.DB.prepare(
    `INSERT OR IGNORE INTO collection_items (collection_id, upload_id, added_at)
     SELECT ?, id, ? FROM uploads WHERE id = ? AND install_id = ?`,
  ).bind(collectionID, added + index, u, accountID)));
  return null;
}

async function rename(env: Env, id: string, name: string): Promise<void> {
  const title = clean(name, 80);
  if (title) await env.DB.prepare("UPDATE collections SET name = ? WHERE id = ?").bind(title, id).run();
}

/** Deletes the collection, not its files. */
async function deleteCollection(env: Env, id: string): Promise<void> {
  await env.DB.batch([
    env.DB.prepare("DELETE FROM collection_items WHERE collection_id = ?").bind(id),
    env.DB.prepare("DELETE FROM collections WHERE id = ?").bind(id),
    ...forgetAccess(env, `c:${id}`),
  ]);
}

/** Taken out of every collection along with the upload. */
export function forgetItem(env: Env, uploadID: string): D1PreparedStatement {
  return env.DB.prepare("DELETE FROM collection_items WHERE upload_id = ?").bind(uploadID);
}

export function extension(name: string): string {
  return name.split(".").pop()!.toLowerCase();
}
