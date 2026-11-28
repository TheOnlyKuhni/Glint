// The text in uploaded screenshots (read by Glint on the Mac), so the library can find uploads by what they show.

import type { Env, Install } from "./index";
import { json } from "./util";

/** At most this much text per upload. */
const MAX_TEXT = 20_000;

/** `PUT /v1/uploads/<id>/text` with `{ "text": "…" }`: the owner's Glint stores the text it found in the upload. */
export async function setText(request: Request, install: Install, env: Env, id: string): Promise<Response> {
  const row = await env.DB.prepare("SELECT id FROM uploads WHERE id = ? AND install_id = ?").bind(id, install.id).first();
  if (!row) return json({ error: "not_found", message: "This upload doesn't exist any more." }, 404);
  const body = await request.json<{ text?: unknown }>().catch(() => ({ text: undefined }));
  if (typeof body.text !== "string") return json({ error: "bad_request", message: "The text is missing." }, 400);
  const text = body.text.slice(0, MAX_TEXT);
  await env.DB.prepare("INSERT INTO upload_text (upload_id, text) VALUES (?1, ?2) ON CONFLICT(upload_id) DO UPDATE SET text = ?2")
    .bind(id, text).run();
  return json({ ok: true });
}

/** Removes an upload's text along with the upload. */
export function forgetText(env: Env, id: string): D1PreparedStatement {
  return env.DB.prepare("DELETE FROM upload_text WHERE upload_id = ?").bind(id);
}

/**
 * The search part of the uploads list (`?q=`): uploads whose name or text has every word (up to 8), ignoring case.
 * `u` is the uploads table, `t` the text joined to it.
 */
export function searchFilter(query: string | null): { sql: string; binds: string[] } {
  const words = (query ?? "").toLowerCase().split(/\s+/).filter(Boolean).slice(0, 8);
  const like = (w: string) => `%${w.replace(/[\\%_]/g, (c) => `\\${c}`)}%`;
  return {
    sql: words.map(() => " AND (lower(u.name) LIKE ? ESCAPE '\\' OR lower(COALESCE(t.text, '')) LIKE ? ESCAPE '\\')").join(""),
    binds: words.flatMap((w) => [like(w), like(w)]),
  };
}
