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
  .grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(190px, 1fr)); gap: 16px; margin: 14px 0 8px; }
  .tile { position: relative; background: var(--box); border: 1px solid var(--line); border-radius: 12px; }
  .tile:has(.menu[open]) { z-index: 20; }
  .tile .thumb { display: block; aspect-ratio: 4 / 3; background: #0e0e0e; border-radius: 11px 11px 0 0; overflow: hidden; }
  .tile .thumb img { width: 100%; height: 100%; object-fit: cover; display: block; transition: transform .2s; }
  .tile .thumb:hover img { transform: scale(1.03); }
  .tile .thumb .video { display: grid; place-items: center; height: 100%; color: var(--dim); }
  .tile .thumb .video svg { width: 34px; height: 34px; }
  .tile .info { padding: 10px 12px 8px; }
  .tile .title { font-size: 13px; font-weight: 600; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; color: var(--text); }
  .tile .sub { font-size: 12px; color: var(--dim); margin-top: 1px; }
  .tile-bar { display: flex; align-items: center; gap: 2px; padding: 0 8px 10px 10px; }
  .tile-bar .grow { flex: 1; }
  .tile-bar form { margin: 0; }
  svg.icon { width: 15px; height: 15px; display: block; }

  .mode-public { --mode: #4cc38a; } .mode-private { --mode: #f5a524; }
  .mode-password { --mode: #a78bfa; } .mode-invite { --mode: #38bdf8; }
  .menu { position: relative; }
  .chip { display: inline-flex; align-items: center; gap: 6px; height: 28px; padding: 0 9px 0 8px; border-radius: 999px;
          background: #262626; border: 1px solid #353535; color: var(--text); font-size: 12px; font-weight: 600;
          cursor: pointer; list-style: none; user-select: none; -webkit-user-select: none; transition: background .15s; }
  .chip::-webkit-details-marker { display: none; }
  .chip:hover, .menu[open] .chip { background: #303030; }
  .chip .mode-icon { color: var(--mode); }
  .chip .chevron { width: 10px; height: 10px; opacity: .55; transition: transform .15s; }
  .menu[open] .chip .chevron { transform: rotate(180deg); }
  .panel { position: absolute; left: 0; top: calc(100% + 6px); width: 272px; padding: 6px; border-radius: 14px;
           background: #1e1e1e; border: 1px solid #383838; box-shadow: 0 18px 50px rgb(0 0 0 / 60%); }
  .panel.flip { left: auto; right: 0; }
  .panel-title { font-size: 11px; font-weight: 600; letter-spacing: .06em; text-transform: uppercase; color: var(--dim); padding: 6px 8px 6px; }
  .panel form { margin: 0; }
  .option { display: flex; align-items: center; gap: 10px; width: 100%; padding: 8px; border: 0; border-radius: 9px;
            background: transparent; color: var(--text); font: inherit; text-align: left; cursor: pointer; }
  button.option:hover { background: #2a2a2a; filter: none; }
  .option .badge { flex: none; width: 30px; height: 30px; border-radius: 9px; display: grid; place-items: center;
                   color: var(--mode); background: color-mix(in srgb, var(--mode) 16%, transparent); }
  .option .text { flex: 1; min-width: 0; display: flex; flex-direction: column; line-height: 1.3; }
  .option .text b { font-size: 13px; font-weight: 600; }
  .option .text small { font-size: 11.5px; color: var(--dim); }
  .option .check { color: var(--accent); visibility: hidden; }
  .option.selected .check { visibility: visible; }
  .option.static { cursor: default; }
  .password-row { display: flex; gap: 6px; padding: 0 8px 8px 48px; }
  .password-row input { flex: 1; min-width: 0; height: 30px; padding: 0 10px; border-radius: 8px; border: 1px solid #3a3a3a;
                        background: #141414; color: var(--text); font: inherit; font-size: 13px; }
  .password-row input:focus { outline: 2px solid color-mix(in srgb, var(--accent) 60%, transparent); outline-offset: 0; }
  .password-row button { height: 30px; padding: 0 12px; font-size: 12px; }
  .icon-button { width: 30px; height: 30px; padding: 0; display: grid; place-items: center; border-radius: 8px;
                 background: transparent; color: var(--dim); transition: background .15s, color .15s; }
  .icon-button:hover { background: #2c2c2c; color: var(--text); filter: none; }
  .icon-button.danger { background: transparent; color: var(--dim); }
  .icon-button.danger:hover { background: #3a2222; color: #ff8a80; }
  .icon-button .done { display: none; color: #4cc38a; }
  .icon-button.copied .done { display: block; } .icon-button.copied .idle { display: none; }
  .pick { position: absolute; top: 8px; left: 8px; z-index: 2; cursor: pointer; opacity: 0; transition: opacity .15s; }
  .tile:hover .pick, .pick:has(input:checked), body.selecting .pick { opacity: 1; }
  .pick input { position: absolute; opacity: 0; pointer-events: none; }
  .pick span { width: 24px; height: 24px; border-radius: 50%; display: grid; place-items: center; color: transparent;
               background: rgb(0 0 0 / 45%); border: 2px solid rgb(255 255 255 / 85%); backdrop-filter: blur(4px); }
  .pick input:checked + span { background: var(--accent); border-color: #fff; color: #fff; }
  .pick span svg { width: 14px; height: 14px; }
  .tile:has(.pick input:checked) { outline: 2px solid var(--accent); outline-offset: 1px; }
  .collect-bar { position: fixed; left: 50%; bottom: 18px; transform: translate(-50%, 140%); display: flex; align-items: center;
                 gap: 8px; padding: 8px 8px 8px 16px; border-radius: 16px; background: #222; border: 1px solid #3a3a3a;
                 box-shadow: 0 18px 50px rgb(0 0 0 / 60%); transition: transform .2s; z-index: 30; max-width: calc(100vw - 20px); }
  body.selecting .collect-bar { transform: translate(-50%, 0); }
  .collect-bar .count { font-size: 13px; font-weight: 600; white-space: nowrap; }
  .collect-bar select, .collect-bar input { height: 32px; border-radius: 8px; border: 1px solid #3a3a3a; background: #141414;
                                            color: var(--text); font: inherit; font-size: 13px; padding: 0 10px; min-width: 0; }
  .collect-bar input { width: 180px; }
  .collect-bar button { height: 32px; white-space: nowrap; }
  .tile .thumb.covers { display: grid; gap: 2px; background: #0e0e0e; }
  .covers-2 { grid-template-columns: 1fr 1fr; } .covers-3, .covers-4 { grid-template-columns: 1fr 1fr; grid-template-rows: 1fr 1fr; }
  .covers-3 img:first-child { grid-row: span 2; }
  .covers img { width: 100%; height: 100%; object-fit: cover; min-height: 0; }
  a.chip { text-decoration: none; }
  .owner-tools { display: flex; flex-wrap: wrap; align-items: center; gap: 8px; margin: 4px 0 6px; }
  header .icon-button { flex: none; }
  /* An open menu sits above everything after it (tiles, images). */
  .menu[open] { z-index: 40; }
  .page-head { display: flex; align-items: center; justify-content: space-between; gap: 12px; }
  .account-menu .panel { left: auto; right: 0; width: 240px; }
  .account-menu summary { list-style: none; cursor: pointer; }
  .account-menu summary::-webkit-details-marker { display: none; }
  .badge.plain { color: var(--text); background: #2c2c2c; }
  a.option, .prose a.option, .prose a.collection-body { text-decoration: none; color: var(--text); }
  a.option:hover { background: #2a2a2a; }

  .collections { grid-template-columns: repeat(auto-fill, minmax(230px, 1fr)); }
  .collection-card { position: relative; display: flex; flex-direction: column; border-radius: 14px; border: 1px solid var(--line);
                     background: linear-gradient(160deg, #272727, #1c1c1c);
                     transition: border-color .15s, box-shadow .15s, background-color .15s; }
  .collection-card:hover { border-color: #3d3d3d; background-color: #262626; box-shadow: 0 8px 24px rgb(0 0 0 / 35%), inset 0 0 0 100vmax rgb(255 255 255 / 3%); }
  .collection-card:has(.menu[open]) { z-index: 20; }
  .collection-body { display: block; padding: 14px 14px 12px; color: var(--text); text-decoration: none; }
  /* The whole card opens the collection; the buttons in its bar sit above that. */
  .collection-body::after { content: ""; position: absolute; inset: 0; border-radius: 13px; }
  .collection-body:focus-visible { outline: none; }
  .collection-card:has(.collection-body:focus-visible) { outline: 2px solid var(--accent); outline-offset: 2px; }
  .collection-card .tile-bar { position: relative; z-index: 1; pointer-events: none; }
  .collection-card .tile-bar > * { pointer-events: auto; }
  .collection-icon { transition: transform .15s; }
  .collection-card:hover .collection-icon { transform: scale(1.06); }
  .collection-icon { width: 34px; height: 34px; border-radius: 10px; display: grid; place-items: center; margin-bottom: 10px;
                     color: #8db8ff; background: color-mix(in srgb, var(--accent) 20%, transparent); }
  .collection-icon svg { width: 18px; height: 18px; }
  .collection-name { display: block; font-size: 15px; font-weight: 650; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  .facts { display: grid; grid-template-columns: 1fr 1fr; gap: 8px 12px; margin: 12px 0 0; }
  .facts dt { font-size: 10.5px; font-weight: 600; letter-spacing: .06em; text-transform: uppercase; color: var(--dim); }
  .facts dd { margin: 1px 0 0; font-size: 13px; font-weight: 600; }

  .back-button { display: inline-flex; align-items: center; gap: 3px; height: 30px; padding: 0 10px 0 5px; margin-top: 18px;
                 border-radius: 8px; color: var(--dim); text-decoration: none; font-size: 13px; font-weight: 600; }
  .back-button:hover { background: #2a2a2a; color: var(--text); }
  .back-button svg { width: 16px; height: 16px; }
  .title-row { display: flex; align-items: center; gap: 6px; min-height: 58px; }
  .title-row h1 { margin: 8px 0; overflow-wrap: anywhere; }
  .title-row .rename-form { display: none; flex: 1; align-items: center; gap: 8px; margin: 8px 0; }
  .title-row.renaming h1, .title-row.renaming > .icon-button { display: none; }
  .title-row.renaming .rename-form { display: flex; }
  .rename-form input { flex: 1; min-width: 0; max-width: 520px; height: 40px; padding: 0 10px; border-radius: 9px; font: inherit;
                       font-size: 22px; font-weight: 700; color: var(--text); background: #141414; border: 1px solid #3a3a3a; }
  .rename-form input:focus { outline: 2px solid color-mix(in srgb, var(--accent) 60%, transparent); }
  .danger-zone { display: flex; align-items: center; justify-content: space-between; gap: 16px; margin-top: 44px; padding: 14px 16px;
                 border: 1px solid #4a2626; border-radius: 12px; background: #211919; }
  .danger-zone .hint { font-size: 12.5px; margin-top: 2px; }
  .danger-button { background: #b3261e; white-space: nowrap; }

  .settings { display: flex; flex: 1; width: 100%; max-width: 980px; margin: 0 auto; }
  .settings-nav { flex: none; width: 220px; display: flex; flex-direction: column; gap: 2px; padding: 18px 12px;
                  border-right: 1px solid var(--line); }
  .settings-nav .back-button { margin: 0 0 12px; align-self: flex-start; }
  .nav-item { display: flex; align-items: center; gap: 10px; padding: 6px 8px; border-radius: 8px; color: var(--text);
              text-decoration: none; font-size: 13.5px; }
  .nav-item:hover { background: #242424; }
  .nav-item.selected { background: #303030; }
  .nav-icon { width: 24px; height: 24px; border-radius: 6px; display: grid; place-items: center; color: #fff; }
  .nav-icon svg { width: 14px; height: 14px; }
  .nav-icon.devices { background: linear-gradient(#4594f7, #2e64f5); }
  .nav-icon.passkeys { background: linear-gradient(#8048c8, #5731b0); }
  .settings-content { flex: 1; min-width: 0; padding: 4px 28px 28px; }
  .settings-content h1 { font-size: 22px; }
  .row-icon { color: var(--dim); } .row-icon svg { width: 18px; height: 18px; }
  @media (max-width: 560px) {
    .settings { flex-direction: column; }
    .settings-nav { width: auto; flex-direction: row; flex-wrap: wrap; align-items: center; padding: 10px 12px;
                    border-right: 0; border-bottom: 1px solid var(--line); }
    .settings-nav .back-button { margin: 0 6px 0 0; }
    .settings-content { padding: 0 14px 20px; }
    .danger-zone { flex-direction: column; align-items: flex-start; }
    .collect-bar { left: 10px; right: 10px; transform: translateY(140%); flex-wrap: wrap; }
    body.selecting .collect-bar { transform: none; }
    .collect-bar input { width: auto; flex: 1; }
    .grid { grid-template-columns: repeat(2, minmax(0, 1fr)); gap: 10px; }
    .panel, .panel.flip { position: fixed; left: 10px; right: 10px; bottom: 10px; top: auto; width: auto; padding: 8px 8px 12px; }
    .menu[open]::before { content: ""; position: fixed; inset: 0; background: rgb(0 0 0 / 45%); }
  }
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
  .wide { max-width: 1100px; width: 100%; }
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
export function lockedPage(path: string, kind: "file" | "collection", visibility: string, problem = ""): string {
  const thing = kind === "file" ? "file" : "collection";
  const signIn = `<p class="hint">Is it yours? <a href="/login?next=${path}">Sign in to your library</a>.</p>`;
  const body = visibility === "password" ? `
  <h1>🔒 This ${thing} needs a password</h1>
  <p>Ask the person who shared it for the password.</p>
  ${problem ? `<p class="problem">${escape(problem)}</p>` : ""}
  <form method="post" action="${path}/unlock">
    <p><input type="password" name="password" autocomplete="off" autofocus required></p>
    <p><button type="submit">Open</button></p>
  </form>
  ${signIn}` : visibility === "invite" ? `
  <h1>🔒 Shared with invited people</h1>
  <p>${escape(problem || "Open the invite link you were sent. Each invite link works in one browser.")}</p>
  ${signIn}` : `
  <h1>🔒 This ${thing} is private</h1>
  <p>Only the person who shared it can see it.</p>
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
  collections: { id: string; name: string; url: string; count: number; size: number; views: number; visibility: string; updatedAt: string }[];
  origin: string;
  used: number;
  quota: number;
  uploads: (Upload & { visibility: string })[];
}

/** The library: storage, every upload as a tile (copy, open, delete), devices and passkeys. */
export function libraryPage(data: LibraryData): string {
  const percent = Math.min(100, Math.round((data.used / Math.max(1, data.quota)) * 100));
  const tiles = data.uploads.map((u) => {
    const ext = u.name.split(".").pop()!.toLowerCase();
    const file = `/${u.id}.${ext}`;
    const isVideo = u.content_type.startsWith("video/");
    const days = Math.max(1, Math.ceil((u.expires_at - Date.now() / 1000) / 86_400));
    return `<div class="tile" id="u-${u.id}">
  <label class="pick" title="Select"><input type="checkbox" name="upload" value="${u.id}" form="collect"><span>${icon("check")}</span></label>
  <a class="thumb" href="/${u.id}">${isVideo ? `<div class="video">${icon("play")}</div>` : `<img src="${file}" alt="" loading="lazy">`}</a>
  <div class="info"><div class="title" title="${escape(u.name)}">${escape(u.name)}</div>
  <div class="sub">${megabytes(u.size)} · ${u.views} view${u.views === 1 ? "" : "s"} · ${days} day${days === 1 ? "" : "s"} left</div></div>
  <div class="tile-bar">
    ${accessMenu(`/library/access/${u.id}`, u.visibility)}
    <span class="grow"></span>
    <button class="icon-button" data-copy="${data.origin}/${u.id}" title="Copy link">${icon("link", "idle")}${icon("check", "done")}</button>
    <form method="post" action="/library/delete/${u.id}" data-confirm="Delete ${escape(u.name)}? Its link stops working for everyone.">
      <button class="icon-button danger" type="submit" title="Delete">${icon("trash")}</button></form>
  </div>
</div>`;
  }).join("\n");

  return page("Glint Cloud library", `
<div class="prose wide">
  <div class="page-head">
    <h1>Your library <span class="beta">Beta</span></h1>
    ${accountMenu()}
  </div>
  ${data.problem ? `<p class="problem">${escape(data.problem)}</p>` : ""}
  <div class="bar"><div style="width:${percent}%"></div></div>
  <p class="hint">${megabytes(data.used)} of ${megabytes(data.quota)} used · ${data.uploads.length} upload${data.uploads.length === 1 ? "" : "s"}</p>

  <h2 id="collections">Collections</h2>
  ${data.collections.length ? `<div class="grid collections">${data.collections.map(collectionCard).join("\n")}</div>`
    : '<p class="hint">Share several files with one link: select them below, then choose Add to Collection.</p>'}

  <h2>Uploads</h2>
  ${data.uploads.length ? `<div class="grid">${tiles}</div>` : "<p>Nothing uploaded yet. Upload from Glint with the cloud button on a Quick Access card.</p>"}

  <form id="collect" class="collect-bar" method="post" action="/library/collect">
    <span class="count" data-selected-count>0 selected</span>
    <select name="collection" data-collection-choice>
      <option value="new">New collection…</option>
      ${data.collections.map((c) => `<option value="${c.id}">${escape(c.name)}</option>`).join("")}
    </select>
    <input name="name" placeholder="Name, like “Login bug”" maxlength="80" data-new-name>
    <button type="submit">Add to Collection</button>
    <button type="button" class="small" data-action="clear-selection">Clear</button>
  </form>

</div>`, "", true);
}

/** The menu button at the top right of the library: Settings and Sign Out. */
function accountMenu(): string {
  return `<details class="menu account-menu" data-menu>
  <summary class="icon-button" title="Menu">${icon("menu")}</summary>
  <div class="panel">
    <a class="option" href="/library/settings"><span class="badge plain">${icon("gear")}</span><span class="text"><b>Settings</b><small>Devices and passkeys</small></span></a>
    <form method="post" action="/logout" data-confirm="Sign out of Glint Cloud on this device?">
      <button class="option" type="submit"><span class="badge plain">${icon("logout")}</span><span class="text"><b>Sign Out</b><small>This browser only</small></span></button></form>
  </div>
</details>`;
}

interface SettingsData {
  devices: { id: string; kind: string; name: string; created_at: number; last_seen: number; current: boolean }[];
  passkeys: { id: string; name: string; created_at: number; last_used: number | null }[];
}

/** The library's settings, laid out like Glint's: sections on the left, the chosen one on the right. */
export function settingsPage(section: "devices" | "passkeys", data: SettingsData): string {
  const sections = [
    { id: "devices", title: "Devices", icon: "laptop", tint: "devices" },
    { id: "passkeys", title: "Passkeys", icon: "key", tint: "passkeys" },
  ];
  const nav = sections.map((x) => `<a class="nav-item${x.id === section ? " selected" : ""}" href="/library/settings/${x.id}">
    <span class="nav-icon ${x.tint}">${icon(x.icon)}</span>${x.title}</a>`).join("\n");

  // Glint on each Mac first, then the browsers ("Safari on iPhone"; older rows were saved as "iPhone · Safari").
  const ordered = [...data.devices].sort((x, y) => (x.kind === "mac" ? 0 : 1) - (y.kind === "mac" ? 0 : 1) || x.created_at - y.created_at);
  const devices = ordered.map((d) => {
    const name = d.kind === "mac" ? d.name : d.name.replace(/^(.+) · (.+)$/, "$2 on $1");
    const kind = d.kind === "mac" ? "Glint" : "Browser";
    return `<div class="row">
  <span class="row-icon">${icon(d.kind === "mac" ? "laptop" : /iPhone|Android/.test(d.name) ? "phone" : "globe")}</span>
  <div class="grow"><div>${escape(name)}${d.current ? ' <span class="beta">This browser</span>' : ""}</div>
  <div class="sub hint">${kind} · added ${date(d.created_at)} · last seen ${ago(d.last_seen)}</div></div>
  ${d.current ? "" : `<form method="post" action="/library/devices/${d.id}/remove" data-confirm="Remove ${escape(d.name)}? It's signed out of Glint Cloud.">
    <button class="small danger" type="submit">Remove</button></form>`}
</div>`;
  }).join("\n");

  const passkeys = data.passkeys.map((p) => `<div class="row">
  <span class="row-icon">${icon("key")}</span>
  <div class="grow"><div>Passkey from ${escape(p.name)}</div>
  <div class="sub hint">added ${date(p.created_at)}${p.last_used ? ` · last used ${ago(p.last_used)}` : " · not used yet"}</div></div>
  <form method="post" action="/library/passkeys/${escape(p.id)}/remove" data-confirm="Remove this passkey? It can't sign in any more.">
    <button class="small danger" type="submit">Remove</button></form>
</div>`).join("\n");

  const content = section === "devices" ? `
    <h1>Devices</h1>
    <p class="hint">Glint on your Macs and every browser signed in to this library. Each browser signs in on its own, so a Mac
    shows up once for Glint and once more for each browser you opened the library in.</p>
    <div class="rows">${devices}</div>
    <p class="hint">To add a phone or another computer, choose Add a Device in Glint on your Mac (Settings › Cloud).</p>` : `
    <h1>Passkeys</h1>
    <p class="hint">With a passkey, a browser signs in again with Face ID or Touch ID, without a code from your Mac. Passkeys sync
    with your iCloud Keychain or password manager.</p>
    ${data.passkeys.length ? `<div class="rows">${passkeys}</div>` : ""}
    <p><button data-action="passkey-add">Add a Passkey</button></p>
    <p id="passkey-status" class="problem"></p>`;

  return page("Settings · Glint Cloud", `
<div class="settings">
  <aside class="settings-nav">
    <a class="back-button" href="/library">${icon("left")}Library</a>
    ${nav}
  </aside>
  <section class="settings-content">${content}</section>
</div>`, "", true);
}

/** "3 minutes ago", "yesterday", "12 Nov 2026". */
function ago(seconds: number): string {
  const elapsed = Date.now() / 1000 - seconds;
  if (elapsed < 60) return "just now";
  if (elapsed < 3600) return `${Math.round(elapsed / 60)} min ago`;
  if (elapsed < 86_400) return `${Math.round(elapsed / 3600)} h ago`;
  if (elapsed < 2 * 86_400) return "yesterday";
  if (elapsed < 7 * 86_400) return `${Math.floor(elapsed / 86_400)} days ago`;
  return date(seconds);
}

/** A collection in the library: a block with its name and facts (no images), its access menu and Copy Link. */
function collectionCard(c: LibraryData["collections"][number]): string {
  const fact = (label: string, value: string) => `<div><dt>${label}</dt><dd>${value}</dd></div>`;
  return `<div class="collection-card">
  <a class="collection-body" href="/c/${c.id}">
    <span class="collection-icon">${icon("stack")}</span>
    <span class="collection-name" title="${escape(c.name)}">${escape(c.name)}</span>
    <dl class="facts">
      ${fact("Files", String(c.count))}${fact("Size", megabytes(c.size))}
      ${fact("Updated", ago(Date.parse(c.updatedAt) / 1000))}${fact("Views", String(c.views))}
    </dl>
  </a>
  <div class="tile-bar">
    ${accessMenu(`/library/collections/${c.id}/access`, c.visibility, true)}
    <span class="grow"></span>
    <button class="icon-button" data-copy="${c.url}" title="Copy link">${icon("link", "idle")}${icon("check", "done")}</button>
  </div>
</div>`;
}

/** A shared collection: its files as a grid. Its owner also gets the tools: who can see it, rename, remove, delete. */
export function collectionPage(c: { id: string; name: string }, items: Upload[], origin: string, isPublic: boolean,
                               ownerVisibility: string | null, problem = ""): string {
  const owner = ownerVisibility !== null;
  const tiles = items.map((u) => {
    const file = `/c/${c.id}/${u.id}.${u.name.split(".").pop()!.toLowerCase()}`;
    const isVideo = u.content_type.startsWith("video/");
    return `<div class="tile">
  <a class="thumb" href="/c/${c.id}/${u.id}">${isVideo ? `<div class="video">${icon("play")}</div>` : `<img src="${file}" alt="" loading="lazy">`}</a>
  <div class="info"><div class="title" title="${escape(u.name)}">${escape(u.name)}</div><div class="sub">${megabytes(u.size)}</div></div>
  ${owner ? `<div class="tile-bar"><span class="grow"></span>
    <form method="post" action="/library/collections/${c.id}/remove/${u.id}"><button class="icon-button danger" title="Remove from this collection">${icon("x")}</button></form></div>` : ""}
</div>`;
  }).join("\n");
  const first = items.find((u) => u.content_type.startsWith("image/"));
  const og = isPublic ? [
    `<meta property="og:title" content="${escape(c.name)}">`,
    `<meta property="og:site_name" content="Glint">`,
    `<meta property="og:description" content="${items.length} file${items.length === 1 ? "" : "s"} shared with Glint">`,
    first ? `<meta property="og:image" content="${origin}/c/${c.id}/${first.id}.${first.name.split(".").pop()!.toLowerCase()}"><meta name="twitter:card" content="summary_large_image">` : "",
  ].join("\n") : '<meta name="robots" content="noindex, nofollow">';
  const title = owner ? `
  <a class="back-button" href="/library#collections">${icon("left")}Library</a>
  <div class="title-row" data-rename>
    <h1>${escape(c.name)}</h1>
    <button class="icon-button" data-action="rename" title="Rename">${icon("pen")}</button>
    <form class="rename-form" method="post" action="/library/collections/${c.id}/rename">
      <input name="name" value="${escape(c.name)}" maxlength="80" required aria-label="Name">
      <button type="submit">Save</button>
      <button type="button" class="small" data-action="rename-cancel">Cancel</button>
    </form>
  </div>` : `<h1>${escape(c.name)}</h1>`;
  const tools = owner ? `
  <div class="owner-tools">
    ${accessMenu(`/library/collections/${c.id}/access`, ownerVisibility)}
    <button class="icon-button" data-copy="${origin}/c/${c.id}" title="Copy link">${icon("link", "idle")}${icon("check", "done")}</button>
  </div>
  ${problem ? `<p class="problem">${escape(problem)}</p>` : ""}
  <p class="hint">Whoever can see this collection sees all its files, whatever each file's own setting is.${ownerVisibility === "public" ? "" :
    " You're signed in, so you're never asked for a password or an invite: open the link in a private window to see what others see."}</p>` : "";
  const danger = owner ? `
  <div class="danger-zone">
    <div><b>Delete this collection</b><div class="hint">Its link stops working. The files stay in your library.</div></div>
    <form method="post" action="/library/collections/${c.id}/delete"
          data-confirm="Delete “${escape(c.name)}”? Its link stops working for everyone. The files stay in your library.">
      <button class="danger-button" type="submit">Delete Collection</button></form>
  </div>` : "";
  return page(c.name, `
<div class="prose wide">
  ${title}
  <p class="hint">${isPublic || owner ? "" : "🔒 Not public · "}${items.length} file${items.length === 1 ? "" : "s"}</p>
  ${tools}
  ${items.length ? `<div class="grid">${tiles}</div>` : '<p class="hint">This collection is empty: its files were removed or have expired.</p>'}
  ${danger}
</div>`, og, owner);
}

/** One file of a collection, with the way back and to its neighbors. */
export function collectionItemPage(c: { id: string; name: string }, u: Upload, previous: Upload | null, next: Upload | null,
                                   origin: string, isPublic: boolean): string {
  const ext = u.name.split(".").pop()!.toLowerCase();
  const file = `${origin}/c/${c.id}/${u.id}.${ext}`;
  const media = u.content_type.startsWith("video/")
    ? `<video src="${file}" controls playsinline preload="metadata"></video>`
    : ["image/png", "image/jpeg", "image/gif"].includes(u.content_type)
      ? `<img src="${file}" srcset="${file} ${u.scale}x" alt="${escape(u.name)}">`
      : `<div class="card"><h1>${escape(u.name)}</h1><p>Browsers can't show this file type. Download it to open it.</p></div>`;
  const step = (other: Upload | null, label: string, name: string) => other
    ? `<a class="icon-button" href="/c/${c.id}/${other.id}" title="${label}">${icon(name)}</a>`
    : `<span class="icon-button" style="opacity:.3">${icon(name)}</span>`;
  return page(`${u.name} · ${c.name}`, `
<header>
  <a class="icon-button" href="/c/${c.id}" title="Back to the collection">${icon("grid")}</a>
  <div class="grow">
    <div class="name">${escape(u.name)}</div>
    <div class="meta">${escape(c.name)} · ${megabytes(u.size)}</div>
  </div>
  ${step(previous, "Previous", "left")}${step(next, "Next", "right")}
  <a class="button" href="${file}?download">Download</a>
</header>
<main>${media}</main>`, isPublic ? "" : '<meta name="robots" content="noindex, nofollow">');
}

/** Small line icons (Lucide-style strokes, drawn here). */
const icons: Record<string, string> = {
  globe: '<circle cx="12" cy="12" r="9"/><path d="M3 12h18M12 3a14 14 0 0 1 0 18M12 3a14 14 0 0 0 0 18"/>',
  lock: '<rect x="5" y="11" width="14" height="10" rx="2"/><path d="M8 11V7a4 4 0 0 1 8 0v4"/>',
  key: '<circle cx="8" cy="15" r="4"/><path d="m10.8 12.2 9.2-9.2M17 6l3 3M14.5 8.5l2 2"/>',
  mail: '<rect x="3" y="5" width="18" height="14" rx="2"/><path d="m3 7 9 6 9-6"/>',
  check: '<path d="m5 12 5 5 9-10"/>',
  chevron: '<path d="m6 9 6 6 6-6"/>',
  link: '<path d="M10 14a4 4 0 0 0 5.7 0l3-3a4 4 0 0 0-5.7-5.7l-1 1"/><path d="M14 10a4 4 0 0 0-5.7 0l-3 3a4 4 0 0 0 5.7 5.7l1-1"/>',
  trash: '<path d="M4 7h16M10 11v6M14 11v6M6 7l1 13h10l1-13M9 7V4h6v3"/>',
  play: '<circle cx="12" cy="12" r="10"/><path d="m10 8 6 4-6 4z" fill="currentColor"/>',
  x: '<path d="M6 6l12 12M18 6 6 18"/>',
  pen: '<path d="M4 20h4L19 9a2.8 2.8 0 0 0-4-4L4 16v4z"/><path d="m13.5 6.5 4 4"/>',
  menu: '<path d="M4 7h16M4 12h16M4 17h16"/>',
  more: '<circle cx="5" cy="12" r="1.6" fill="currentColor"/><circle cx="12" cy="12" r="1.6" fill="currentColor"/><circle cx="19" cy="12" r="1.6" fill="currentColor"/>',
  gear: '<circle cx="12" cy="12" r="3"/><path d="M19.4 15a1.7 1.7 0 0 0 .3 1.8l.1.1a2 2 0 1 1-2.8 2.8l-.1-.1a1.7 1.7 0 0 0-1.8-.3 1.7 1.7 0 0 0-1 1.5V21a2 2 0 1 1-4 0v-.1a1.7 1.7 0 0 0-1.1-1.6 1.7 1.7 0 0 0-1.8.3l-.1.1a2 2 0 1 1-2.8-2.8l.1-.1a1.7 1.7 0 0 0 .3-1.8 1.7 1.7 0 0 0-1.5-1H3a2 2 0 1 1 0-4h.1a1.7 1.7 0 0 0 1.6-1.1 1.7 1.7 0 0 0-.3-1.8l-.1-.1a2 2 0 1 1 2.8-2.8l.1.1a1.7 1.7 0 0 0 1.8.3H9a1.7 1.7 0 0 0 1-1.5V3a2 2 0 1 1 4 0v.1a1.7 1.7 0 0 0 1 1.5 1.7 1.7 0 0 0 1.8-.3l.1-.1a2 2 0 1 1 2.8 2.8l-.1.1a1.7 1.7 0 0 0-.3 1.8V9a1.7 1.7 0 0 0 1.5 1H21a2 2 0 1 1 0 4h-.1a1.7 1.7 0 0 0-1.5 1z"/>',
  logout: '<path d="M15 4h3a2 2 0 0 1 2 2v12a2 2 0 0 1-2 2h-3M10 17l5-5-5-5M15 12H3"/>',
  laptop: '<rect x="4" y="5" width="16" height="11" rx="1.5"/><path d="M2 19h20"/>',
  phone: '<rect x="7" y="2.5" width="10" height="19" rx="2.5"/><path d="M11 18.5h2"/>',
  left: '<path d="m15 6-6 6 6 6"/>',
  right: '<path d="m9 6 6 6-6 6"/>',
  grid: '<rect x="4" y="4" width="7" height="7" rx="1.5"/><rect x="13" y="4" width="7" height="7" rx="1.5"/><rect x="4" y="13" width="7" height="7" rx="1.5"/><rect x="13" y="13" width="7" height="7" rx="1.5"/>',
  stack: '<rect x="4" y="8" width="16" height="12" rx="2"/><path d="M7 5h10M9 2h6"/>',
};

function icon(name: string, extra = ""): string {
  return `<svg class="icon ${extra}" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">${icons[name]}</svg>`;
}

/** The four "who can see" settings as the library shows them. */
const modes: Record<string, { icon: string; short: string; title: string; detail: string }> = {
  public: { icon: "globe", short: "Anyone", title: "Anyone with the link", detail: "Link previews in chats show it too" },
  private: { icon: "lock", short: "Only me", title: "Only me", detail: "Your Macs and signed-in browsers" },
  password: { icon: "key", short: "Password", title: "People with a password", detail: "Viewers type it once" },
  invite: { icon: "mail", short: "Invited", title: "Invited people", detail: "Manage invite links in Glint" },
};

/** A tile's "who can see" chip and its menu. Choosing an option saves it right away. */
function accessMenu(action: string, current: string, fromLibrary = false): string {
  const back = fromLibrary ? '<input type="hidden" name="return" value="library">' : "";
  const mode = modes[current] ?? modes.public;
  const option = (value: string) => {
    const m = modes[value];
    return `<button class="option mode-${value}${current === value ? " selected" : ""}" name="visibility" value="${value}">
      <span class="badge">${icon(m.icon)}</span>
      <span class="text"><b>${m.title}</b><small>${m.detail}</small></span>
      ${icon("check", "check")}</button>`;
  };
  const password = modes.password;
  return `<details class="menu" data-menu>
  <summary class="chip mode-${current in modes ? current : "public"}" title="Who can see it: ${mode.title}">
    ${icon(mode.icon, "mode-icon")}${mode.short}${icon("chevron", "chevron")}</summary>
  <div class="panel">
    <div class="panel-title">Who can see it</div>
    <form method="post" action="${action}">${back}${option("public")}${option("private")}</form>
    <form method="post" action="${action}">${back}
      <input type="hidden" name="visibility" value="password">
      <div class="option static mode-password${current === "password" ? " selected" : ""}">
        <span class="badge">${icon(password.icon)}</span>
        <span class="text"><b>${password.title}</b><small>${current === "password" ? "Set a new password below" : password.detail}</small></span>
        ${icon("check", "check")}</div>
      <div class="password-row">
        <input type="password" name="password" minlength="4" placeholder="${current === "password" ? "New password" : "Password"}" autocomplete="new-password"${current === "password" ? "" : " required"}>
        <button type="submit">${current === "password" ? "Change" : "Set"}</button>
      </div>
    </form>
    ${current === "invite" ? `<div class="option static mode-invite selected"><span class="badge">${icon("mail")}</span>
      <span class="text"><b>${modes.invite.title}</b><small>${modes.invite.detail}</small></span>${icon("check", "check")}</div>` : ""}
  </div>
</details>`;
}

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
    copy.classList.add("copied");
    setTimeout(() => copy.classList.remove("copied"), 1500);
    return;
  }
  // A click outside an open menu closes it.
  for (const menu of document.querySelectorAll("details[data-menu][open]")) {
    if (!menu.contains(event.target) || event.target === menu) menu.open = false;
  }
  const button = event.target.closest("[data-action]");
  if (!button) return;
  if (button.dataset.action === "rename" || button.dataset.action === "rename-cancel") {
    const row = button.closest("[data-rename]");
    const input = row.querySelector("input[name=name]");
    if (button.dataset.action === "rename") {
      row.classList.add("renaming");
      input.focus();
      input.select();
    } else {
      input.value = input.defaultValue;
      row.classList.remove("renaming");
    }
    return;
  }
  status("");
  try {
    if (button.dataset.action === "passkey-add") await addPasskey();
    if (button.dataset.action === "passkey-login") await signInWithPasskey(button.dataset.next || "/library");
  } catch (error) {
    if (error && error.name === "NotAllowedError") return; // cancelled
    status(error.message || String(error));
  }
});

// Selecting uploads shows the Add to Collection bar; "New collection…" shows the name field.
function updateSelection() {
  const picked = document.querySelectorAll('input[name="upload"]:checked').length;
  document.body.classList.toggle("selecting", picked > 0);
  const count = document.querySelector("[data-selected-count]");
  if (count) count.textContent = picked + " selected";
  const choice = document.querySelector("[data-collection-choice]");
  const name = document.querySelector("[data-new-name]");
  if (choice && name) name.style.display = choice.value === "new" ? "" : "none";
}
document.addEventListener("change", (event) => {
  if (event.target.matches('input[name="upload"], [data-collection-choice]')) updateSelection();
});
document.addEventListener("click", (event) => {
  if (!event.target.closest('[data-action="clear-selection"]')) return;
  for (const box of document.querySelectorAll('input[name="upload"]:checked')) box.checked = false;
  updateSelection();
});
document.addEventListener("DOMContentLoaded", updateSelection);

// One menu at a time; a menu that would leave the window opens to the left.
document.addEventListener("toggle", (event) => {
  const menu = event.target;
  if (!menu.matches || !menu.matches("details[data-menu]") || !menu.open) return;
  for (const other of document.querySelectorAll("details[data-menu][open]")) if (other !== menu) other.open = false;
  const panel = menu.querySelector(".panel");
  panel.classList.remove("flip");
  if (panel.getBoundingClientRect().right > window.innerWidth - 8) panel.classList.add("flip");
}, true);

document.addEventListener("keydown", (event) => {
  if (event.key !== "Escape") return;
  for (const menu of document.querySelectorAll("details[data-menu][open]")) menu.open = false;
  const renaming = document.querySelector("[data-rename].renaming");
  if (renaming) {
    const input = renaming.querySelector("input[name=name]");
    input.value = input.defaultValue;
    renaming.classList.remove("renaming");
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
  "MacBook Pro" or "Safari on iPhone"), when they were last used, and the public part of your passkeys. It has no
  email addresses or passwords and doesn't track viewers. Removing a device in Glint or in the library deletes it.</p>
  <p>The service is provided as is, without any warranty.</p>
</div>`);
}
