// The few HTML pages Glint Cloud serves. No scripts; styles are inline.

import type { Env, Upload } from "./index";
import { megabytes } from "./util";

const style = `
  :root { color-scheme: dark; --bg: #171717; --box: #212121; --line: #303030; --text: #e5e5e5; --dim: #9a9a9a; --accent: #3478f6; }
  * { box-sizing: border-box; }
  body { margin: 0; min-height: 100vh; display: flex; flex-direction: column; background: var(--bg); color: var(--text);
         font: 14px/1.45 -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, Helvetica, Arial, sans-serif; }
  header { display: flex; align-items: center; gap: 12px; padding: 12px 16px; border-bottom: 1px solid var(--line); background: var(--box); }
  header .name { font-weight: 600; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  header .meta { color: var(--dim); font-size: 12px; white-space: nowrap; }
  header .grow { flex: 1; min-width: 0; }
  a.button { display: inline-block; padding: 5px 12px; border-radius: 999px; background: var(--accent); color: #fff;
             font-weight: 600; font-size: 13px; text-decoration: none; white-space: nowrap; }
  a.button:hover { filter: brightness(0.92); }
  main { flex: 1; display: flex; align-items: center; justify-content: center; padding: 24px 16px; }
  main img, main video { max-width: 100%; max-height: calc(100vh - 140px); border-radius: 10px; box-shadow: 0 10px 40px rgb(0 0 0 / 45%); }
  .card { max-width: 560px; text-align: center; }
  .card h1 { font-size: 22px; margin: 0 0 8px; }
  .card p, .prose p, .prose li { color: var(--dim); }
  .prose { max-width: 680px; margin: 0 auto; padding: 32px 16px; }
  .prose h1 { font-size: 24px; } .prose h2 { font-size: 16px; margin-top: 24px; color: var(--text); }
  footer { padding: 14px 16px; text-align: center; color: var(--dim); font-size: 12px; }
  footer a, .prose a, .card a { color: var(--dim); }
  .choice { display: block; padding: 4px 0; color: var(--text); }
  textarea, input[type=email], .card input[type=password] { width: 100%; padding: 8px 10px; border-radius: 8px; border: 1px solid var(--line);
                                background: var(--box); color: var(--text); font: inherit; }
  button { padding: 7px 16px; border: 0; border-radius: 999px; background: var(--accent); color: #fff; font: inherit;
           font-weight: 600; cursor: pointer; }
  button:hover { filter: brightness(0.92); }
  .hint { color: var(--dim); font-weight: normal; }
  .problem { color: #ff8a80 !important; }
  .grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(160px, 1fr)); gap: 14px; margin: 12px 0 8px; }
  .tile { background: var(--box); border: 1px solid var(--line); border-radius: 10px; overflow: hidden; }
  .tile .thumb { display: block; aspect-ratio: 4 / 3; background: #0e0e0e; }
  .tile .thumb img { width: 100%; height: 100%; object-fit: cover; display: block; }
  .tile .thumb .video { display: flex; align-items: center; justify-content: center; height: 100%; color: var(--dim); font-size: 13px; }
  .tile .info { padding: 8px 10px; }
  .tile .title { font-size: 13px; font-weight: 600; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; color: var(--text); }
  .tile .sub { font-size: 12px; color: var(--dim); }
  .tile .actions { display: flex; gap: 6px; padding: 0 10px 10px; }
  .access { margin-top: 6px; font-size: 12px; }
  .access summary { cursor: pointer; color: var(--dim); }
  .access form { margin-top: 6px; }
  .access .choice { padding: 2px 0; font-size: 12px; }
  .access input[type=password] { width: 100%; margin-top: 4px; padding: 5px 8px; border-radius: 6px; border: 1px solid var(--line);
                                 background: var(--bg); color: var(--text); font: inherit; }
  .access p { margin: 6px 0 0; }
  .small { padding: 3px 10px; font-size: 12px; background: #2f2f2f; color: var(--text); }
  .danger { background: #3a2222; color: #ff8a80; }
  .bar { height: 6px; border-radius: 3px; background: var(--line); overflow: hidden; margin: 6px 0 4px; }
  .bar div { height: 100%; background: var(--accent); }
  .rows { border: 1px solid var(--line); border-radius: 10px; overflow: hidden; }
  .row { display: flex; align-items: center; gap: 10px; padding: 10px 12px; border-top: 1px solid var(--line); background: var(--box); }
  .row:first-child { border-top: 0; }
  .row .grow { flex: 1; min-width: 0; }
  .row form { margin: 0; }
  .code { font: 600 22px ui-monospace, SFMono-Regular, Menlo, monospace; letter-spacing: 2px; text-transform: uppercase; text-align: center; }
  .wide { max-width: 1100px; }
  .beta { display: inline-block; margin-left: 4px; padding: 0 6px; border-radius: 999px; border: 1px solid var(--line); font-size: 11px; }
`;

function escape(text: string): string {
  return text.replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]!);
}

function page(title: string, body: string, head = "", script = false): string {
  return `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="robots" content="noindex">
<title>${escape(title)}</title>
${head}
<style>${style}</style>
${script ? '<script src="/app.js" defer></script>' : ""}
</head>
<body>
${body}
<footer>Shared with Glint <span class="beta">Cloud Beta</span> · <a href="/terms">Terms</a></footer>
</body>
</html>`;
}

/** The share page: the capture, its name and size, Download and Report. */
export function sharePage(row: Upload, origin: string, isPublic: boolean): string {
  const ext = row.name.split(".").pop()!.toLowerCase();
  const fileURL = `${origin}/${row.id}.${ext}`;
  const isVideo = row.content_type.startsWith("video/");
  const showsInBrowsers = ["image/png", "image/jpeg", "image/gif", "video/mp4", "video/quicktime"].includes(row.content_type);
  const days = Math.max(1, Math.ceil((row.expires_at - Date.now() / 1000) / 86_400));

  const media = !showsInBrowsers
    ? `<div class="card"><h1>${escape(row.name)}</h1><p>Browsers can't show this file type. Download it to open it.</p></div>`
    : isVideo
      ? `<video src="${fileURL}" controls playsinline preload="metadata"></video>`
      : `<img src="${fileURL}" srcset="${fileURL} ${row.scale}x" alt="${escape(row.name)}">`;

  const report = ` · <a href="/${row.id}/report" title="Report this file">Report</a>`;

  // Link previews (Slack, iMessage…) only for public files: they'd show a private file to whoever sees the preview.
  const og = !isPublic ? '<meta name="robots" content="noindex, nofollow">' : [
    `<meta property="og:title" content="${escape(row.name)}">`,
    `<meta property="og:site_name" content="Glint">`,
    `<meta property="og:url" content="${origin}/${row.id}">`,
    isVideo
      ? `<meta property="og:type" content="video.other"><meta property="og:video" content="${fileURL}"><meta property="og:video:type" content="${row.content_type}">`
      : `<meta property="og:type" content="website"><meta property="og:image" content="${fileURL}"><meta name="twitter:card" content="summary_large_image">`,
  ].join("\n");

  return page(row.name, `
<header>
  <div class="grow">
    <div class="name">${escape(row.name)}</div>
    <div class="meta">${isPublic ? "" : "🔒 Not public · "}${megabytes(row.size)} · expires in ${days} day${days === 1 ? "" : "s"}${report}</div>
  </div>
  <a class="button" href="${fileURL}?download">Download</a>
</header>
<main>${media}</main>`, og);
}

/** Why a file can be reported (the form's choices). */
export const reportReasons: Record<string, string> = {
  csam: "Child sexual abuse material",
  illegal: "Other illegal content",
  rights: "Copyright or trademark",
  personal: "Harassment or private information",
  malware: "Malware, phishing or scam",
  other: "Something else",
};

/** The Report link's form. */
export function reportPage(row: Upload, origin: string, problem = ""): string {
  const options = Object.entries(reportReasons)
    .map(([value, label]) => `<label class="choice"><input type="radio" name="reason" value="${value}" required> ${escape(label)}</label>`)
    .join("\n");
  return page("Report a file", `
<div class="prose">
  <h1>Report a file</h1>
  <p>You're reporting <a href="/${row.id}">${escape(`${origin}/${row.id}`)}</a> (${escape(row.name)}).</p>
  ${problem ? `<p class="problem">${escape(problem)}</p>` : ""}
  <form method="post" action="/${row.id}/report">
    <h2>What's wrong with it?</h2>
    ${options}
    <h2>Details <span class="hint">(optional)</span></h2>
    <textarea name="details" rows="4" maxlength="2000" placeholder="Anything that helps us understand the problem"></textarea>
    <h2>Your email <span class="hint">(optional, if you'd like an answer)</span></h2>
    <input type="email" name="contact" maxlength="200" placeholder="you@example.com">
    <p><button type="submit">Send Report</button></p>
  </form>
</div>`);
}

/** A short page with a title and one sentence: errors, expired links, thanks. */
export function messagePage(title: string, message: string): string {
  return page(title, `<main><div class="card"><h1>${escape(title)}</h1><p>${escape(message)}</p></div></main>`);
}

export function homePage(): string {
  return page("Glint Cloud", `
<main><div class="card">
  <h1>Glint Cloud <span class="beta">Beta</span></h1>
  <p>Share links for screenshots and recordings made with Glint, the free screenshot app for the Mac.</p>
  <p><a class="button" href="/library">Open your library</a></p>
  <p><a href="https://github.com/TheOnlyKuhni/Glint">Get Glint on GitHub</a></p>
</div></main>`);
}

/** "Add a Device": the QR code's page. The button (a POST) adds this browser, so link previews don't use the code. */
export function pairPage(code: string, problem = "", next = "/library"): string {
  return page("Add this device", `
<main><div class="card">
  <h1>Add this device</h1>
  <p>This browser will show your Glint Cloud library. Make a code in Glint on your Mac: Settings › Cloud › Add a Device.</p>
  ${problem ? `<p class="problem">${escape(problem)}</p>` : ""}
  <form method="post" action="/pair">
    <input type="hidden" name="next" value="${escape(next)}">
    <p><input class="code" name="code" value="${escape(code)}" placeholder="ABCD-EFGH" maxlength="9" autocomplete="one-time-code" autocapitalize="characters" required></p>
    <p><button type="submit">Add This Device</button></p>
  </form>
</div></main>`);
}

/** A file that isn't public, for someone who can't see it (yet). */
export function lockedPage(id: string, visibility: string, problem = ""): string {
  const signIn = `<p class="hint">Is it yours? <a href="/login?next=/${id}">Sign in to your library</a>.</p>`;
  const body = visibility === "password" ? `
  <h1>🔒 This file needs a password</h1>
  <p>Ask the person who shared it for the password.</p>
  ${problem ? `<p class="problem">${escape(problem)}</p>` : ""}
  <form method="post" action="/${id}/unlock">
    <p><input type="password" name="password" autocomplete="off" autofocus required></p>
    <p><button type="submit">Open</button></p>
  </form>
  ${signIn}` : visibility === "invite" ? `
  <h1>🔒 Shared with invited people</h1>
  <p>${escape(problem || "Open the invite link you were sent. Each invite link works in one browser.")}</p>
  ${signIn}` : `
  <h1>🔒 This file is private</h1>
  <p>Only the person who uploaded it can see it.</p>
  ${signIn}`;
  return page("Not public", `<main><div class="card">${body}</div></main>`);
}

/** Signing in again: a passkey, or the recovery key, or a new code from Glint. */
export function loginPage(problem = "", next = "/library"): string {
  return page("Sign in to Glint Cloud", `
<main><div class="card">
  <h1>Your Glint Cloud library</h1>
  <p>Sign in with a passkey you added before, or add this device with a code from Glint on your Mac.</p>
  ${problem ? `<p class="problem">${escape(problem)}</p>` : ""}
  <p><button data-action="passkey-login" data-next="${escape(next)}">Sign In With a Passkey</button></p>
  <p id="passkey-status" class="problem"></p>
  <p><a href="/pair?next=${encodeURIComponent(next)}">Add this device with a code</a></p>
  <details>
    <summary>Use your recovery key</summary>
    <form method="post" action="/login/recover">
      <input type="hidden" name="next" value="${escape(next)}">
      <p><input class="code" name="key" placeholder="XXXX-XXXX-XXXX-XXXX-XXXX-XXXX" autocomplete="off" autocapitalize="characters" required></p>
      <p><button type="submit">Sign In</button></p>
    </form>
  </details>
</div></main>`, "", true);
}

interface LibraryData {
  problem: string;
  origin: string;
  used: number;
  quota: number;
  uploads: (Upload & { visibility: string })[];
  devices: { id: string; kind: string; name: string; created_at: number; last_seen: number; current: boolean }[];
  passkeys: { id: string; name: string; created_at: number; last_used: number | null }[];
}

/** The library: storage, every upload as a tile (copy, open, delete), devices and passkeys. */
export function libraryPage(data: LibraryData): string {
  const percent = Math.min(100, Math.round((data.used / Math.max(1, data.quota)) * 100));
  const tiles = data.uploads.map((u) => {
    const ext = u.name.split(".").pop()!.toLowerCase();
    const file = `/${u.id}.${ext}`;
    const isVideo = u.content_type.startsWith("video/");
    const days = Math.max(1, Math.ceil((u.expires_at - Date.now() / 1000) / 86_400));
    const label = visibilityLabels[u.visibility] ?? visibilityLabels.public;
    const choice = (value: string, text: string) =>
      `<label class="choice"><input type="radio" name="visibility" value="${value}"${u.visibility === value ? " checked" : ""}> ${text}</label>`;
    return `<div class="tile" id="u-${u.id}">
  <a class="thumb" href="/${u.id}">${isVideo ? '<div class="video">▶︎ Video</div>' : `<img src="${file}" alt="" loading="lazy">`}</a>
  <div class="info"><div class="title" title="${escape(u.name)}">${escape(u.name)}</div>
  <div class="sub">${megabytes(u.size)} · ${u.views} view${u.views === 1 ? "" : "s"} · ${days} day${days === 1 ? "" : "s"} left</div>
  <details class="access"><summary>${label}</summary>
    <form method="post" action="/library/access/${u.id}">
      ${choice("public", "Anyone with the link")}
      ${choice("private", "Only me")}
      ${choice("password", "People with a password")}
      <input type="password" name="password" placeholder="${u.visibility === "password" ? "New password (optional)" : "Password"}" autocomplete="new-password">
      ${u.visibility === "invite" ? choice("invite", "Invited people (manage invites in Glint)") : ""}
      <p><button class="small" type="submit">Save</button></p>
    </form>
  </details></div>
  <div class="actions">
    <button class="small" data-copy="${data.origin}/${u.id}">Copy Link</button>
    <form method="post" action="/library/delete/${u.id}" data-confirm="Delete ${escape(u.name)}? Its link stops working for everyone.">
      <button class="small danger" type="submit">Delete</button></form>
  </div>
</div>`;
  }).join("\n");

  const devices = data.devices.map((d) => `<div class="row">
  <div class="grow"><div>${escape(d.name)}${d.current ? ' <span class="beta">This device</span>' : ""}</div>
  <div class="sub hint">${d.kind === "mac" ? "Glint on a Mac" : "Browser"} · added ${date(d.created_at)} · last seen ${date(d.last_seen)}</div></div>
  ${d.current ? "" : `<form method="post" action="/library/devices/${d.id}/remove" data-confirm="Remove ${escape(d.name)}? It's signed out of Glint Cloud.">
    <button class="small danger" type="submit">Remove</button></form>`}
</div>`).join("\n");

  const passkeys = data.passkeys.map((p) => `<div class="row">
  <div class="grow"><div>Passkey from ${escape(p.name)}</div>
  <div class="sub hint">added ${date(p.created_at)}${p.last_used ? ` · last used ${date(p.last_used)}` : ""}</div></div>
  <form method="post" action="/library/passkeys/${escape(p.id)}/remove" data-confirm="Remove this passkey? It can't sign in any more.">
    <button class="small danger" type="submit">Remove</button></form>
</div>`).join("\n");

  return page("Glint Cloud library", `
<div class="prose wide">
  <h1>Your library <span class="beta">Beta</span></h1>
  ${data.problem ? `<p class="problem">${escape(data.problem)}</p>` : ""}
  <div class="bar"><div style="width:${percent}%"></div></div>
  <p class="hint">${megabytes(data.used)} of ${megabytes(data.quota)} used · ${data.uploads.length} upload${data.uploads.length === 1 ? "" : "s"}</p>
  ${data.uploads.length ? `<div class="grid">${tiles}</div>` : "<p>Nothing uploaded yet. Upload from Glint with the cloud button on a Quick Access card.</p>"}

  <h2 id="devices">Devices</h2>
  <div class="rows">${devices}</div>
  <p class="hint">To add a phone or another computer, choose Add a Device in Glint on your Mac (Settings › Cloud).</p>

  <h2>Passkeys</h2>
  ${data.passkeys.length ? `<div class="rows">${passkeys}</div>` : "<p class=\"hint\">With a passkey, this browser can sign in again with Face ID or Touch ID, without a code from your Mac.</p>"}
  <p><button data-action="passkey-add">Add a Passkey</button></p>
  <p id="passkey-status" class="problem"></p>

  <form method="post" action="/logout" data-confirm="Sign out of Glint Cloud on this device?"><p><button class="small" type="submit">Sign Out</button></p></form>
</div>`, "", true);
}

/** How each "who can see" setting reads in the library. */
const visibilityLabels: Record<string, string> = {
  public: "🌐 Anyone with the link",
  private: "🔒 Only me",
  password: "🔑 Password",
  invite: "✉️ Invited people",
};

function date(seconds: number): string {
  return new Date(seconds * 1000).toLocaleDateString("en-GB", { day: "numeric", month: "short", year: "numeric" });
}

/** The pages' only script: passkeys, Copy Link and confirmations. No libraries. */
export const appScript = `"use strict";
const toBuffer = (s) => { s = s.replace(/-/g, "+").replace(/_/g, "/"); while (s.length % 4) s += "="; return Uint8Array.from(atob(s), (c) => c.charCodeAt(0)).buffer; };
const toBase64URL = (b) => btoa(String.fromCharCode(...new Uint8Array(b))).replace(/\\+/g, "-").replace(/\\//g, "_").replace(/=+$/, "");
const status = (text) => { const el = document.getElementById("passkey-status"); if (el) el.textContent = text; };

async function post(path, body) {
  const response = await fetch(path, { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(body || {}) });
  const data = await response.json().catch(() => ({}));
  if (!response.ok) throw new Error(data.message || "Something went wrong. Please try again.");
  return data;
}

function credentialJSON(credential, extra) {
  return { id: credential.id, rawId: toBase64URL(credential.rawId), type: credential.type,
    authenticatorAttachment: credential.authenticatorAttachment || undefined,
    clientExtensionResults: credential.getClientExtensionResults(), response: extra };
}

async function addPasskey() {
  const { challengeID, options } = await post("/webauthn/register/options");
  const publicKey = { ...options, challenge: toBuffer(options.challenge), user: { ...options.user, id: toBuffer(options.user.id) },
    excludeCredentials: (options.excludeCredentials || []).map((c) => ({ ...c, id: toBuffer(c.id) })) };
  const credential = await navigator.credentials.create({ publicKey });
  const r = credential.response;
  await post("/webauthn/register/verify", { challengeID, response: credentialJSON(credential, {
    clientDataJSON: toBase64URL(r.clientDataJSON), attestationObject: toBase64URL(r.attestationObject),
    transports: r.getTransports ? r.getTransports() : [] }) });
  location.reload();
}

async function signInWithPasskey(next) {
  const { challengeID, options } = await post("/webauthn/login/options");
  const publicKey = { ...options, challenge: toBuffer(options.challenge),
    allowCredentials: (options.allowCredentials || []).map((c) => ({ ...c, id: toBuffer(c.id) })) };
  const credential = await navigator.credentials.get({ publicKey });
  const r = credential.response;
  await post("/webauthn/login/verify", { challengeID, response: credentialJSON(credential, {
    clientDataJSON: toBase64URL(r.clientDataJSON), authenticatorData: toBase64URL(r.authenticatorData),
    signature: toBase64URL(r.signature), userHandle: r.userHandle ? toBase64URL(r.userHandle) : undefined }) });
  location.href = next;
}

document.addEventListener("click", async (event) => {
  const copy = event.target.closest("[data-copy]");
  if (copy) {
    await navigator.clipboard.writeText(copy.dataset.copy);
    const label = copy.textContent;
    copy.textContent = "Copied";
    setTimeout(() => { copy.textContent = label; }, 1500);
    return;
  }
  const button = event.target.closest("[data-action]");
  if (!button) return;
  status("");
  try {
    if (button.dataset.action === "passkey-add") await addPasskey();
    if (button.dataset.action === "passkey-login") await signInWithPasskey(button.dataset.next || "/library");
  } catch (error) {
    if (error && error.name === "NotAllowedError") return; // cancelled
    status(error.message || String(error));
  }
});

document.addEventListener("submit", (event) => {
  const form = event.target.closest("form[data-confirm]");
  if (form && !confirm(form.dataset.confirm)) event.preventDefault();
});
`;

export function termsPage(env: Env): string {
  const contact = env.REPORT_EMAIL
    ? `<a href="mailto:${escape(env.REPORT_EMAIL)}">${escape(env.REPORT_EMAIL)}</a>`
    : "the Glint project on GitHub";
  const quota = megabytes(Number.parseInt(env.QUOTA_BYTES, 10));
  const maxFile = megabytes(Number.parseInt(env.MAX_FILE_BYTES, 10));
  return page("Glint Cloud Terms", `
<div class="prose">
  <h1>Glint Cloud terms <span class="beta">Beta</span></h1>
  <p>Glint Cloud is a free beta service for sharing captures made with Glint. By uploading, you agree to these terms.</p>
  <h2>How it works</h2>
  <ul>
    <li>Anyone who has a link can see the file. Don't upload anything you wouldn't want others to see.</li>
    <li>Every upload is deleted automatically after ${escape(env.KEEP_DAYS)} days. You can delete it earlier from Glint.</li>
    <li>Each Mac can store up to ${quota}, and a single file can be up to ${maxFile}.</li>
    <li>It's a beta: the service may change, pause or end, and files may be lost. Keep your own copies.</li>
  </ul>
  <h2>What you may not upload</h2>
  <ul>
    <li>Anything illegal, including material that sexually exploits children.</li>
    <li>Content that infringes someone else's rights, harasses people or shares their private information.</li>
    <li>Malware, phishing or anything meant to deceive.</li>
  </ul>
  <p>Files that break these rules are removed, and the Mac that uploaded them can be blocked from uploading.</p>
  <h2>Reports and takedowns</h2>
  <p>To report a file, use the Report link on its page, or contact ${contact} with its link.</p>
  <h2>Privacy</h2>
  <p>Glint Cloud stores the files you upload, their names, sizes and view counts, a hashed form of the network
  address that registered your Mac (to limit abuse), and for your library: the names of the devices you add (like
  "MacBook Pro" or "iPhone · Safari"), when they were last used, and the public part of your passkeys. It has no
  email addresses or passwords and doesn't track viewers. Removing a device in Glint or in the library deletes it.</p>
  <p>The service is provided as is, without any warranty.</p>
</div>`);
}
