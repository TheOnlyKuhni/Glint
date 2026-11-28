// Small helpers shared by every part of the Worker.

export function json(body: unknown, status = 200, headers: Record<string, string> = {}): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json; charset=utf-8", "Cache-Control": "no-store", ...headers },
  });
}

/** An HTML page. `scripts` allows the page's own script (/app.js) and requests to this Worker (passkeys). */
export function html(body: string, status = 200, extra: Record<string, string> = {}, scripts = false): Response {
  const script = scripts ? "; script-src 'self'; connect-src 'self'" : "";
  return new Response(body, {
    status,
    headers: {
      "Content-Type": "text/html; charset=utf-8",
      "X-Content-Type-Options": "nosniff",
      "Referrer-Policy": "same-origin",
      "Content-Security-Policy": `default-src 'none'; img-src 'self'; media-src 'self'; style-src 'unsafe-inline'; form-action 'self'${script}`,
      ...extra,
    },
  });
}

export function redirect(location: string, headers: Record<string, string> = {}): Response {
  return new Response(null, { status: 303, headers: { Location: location, "Cache-Control": "no-store", ...headers } });
}


export function now(): number {
  return Math.floor(Date.now() / 1000);
}

export function int(value: string): number {
  return Number.parseInt(value, 10);
}

export function megabytes(bytes: number): string {
  if (bytes < 1_000_000) return `${bytes > 0 ? Math.max(1, Math.round(bytes / 1000)) : 0} KB`;
  return bytes >= 1_000_000_000 ? `${(bytes / 1_000_000_000).toFixed(1)} GB` : `${Math.round(bytes / 1_000_000)} MB`;
}

const alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789";

/** Random letters and digits (62 symbols; the modulo bias of 256 % 62 is negligible for ids). */
export function randomString(length: number): string {
  const bytes = crypto.getRandomValues(new Uint8Array(length));
  return Array.from(bytes, (b) => alphabet[b % alphabet.length]).join("");
}

export async function sha256(text: string): Promise<string> {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(text));
  return Array.from(new Uint8Array(digest), (b) => b.toString(16).padStart(2, "0")).join("");
}

/** A file name that's safe to store and show: no paths or control characters, at most 200 characters. */
export function cleanName(name: string): string {
  return name.replace(/[\u0000-\u001f\u007f/\\]/g, "").trim().slice(-200);
}

/** Text from a form: no control characters except line breaks, trimmed, at most `max` characters. */
export function clean(text: string, max: number): string {
  return text.replace(/[\u0000-\u0009\u000b-\u001f\u007f]+/g, " ").trim().slice(0, max);
}

export function decodeURIComponentSafe(value: string): string {
  try {
    return decodeURIComponent(value);
  } catch {
    return "";
  }
}
