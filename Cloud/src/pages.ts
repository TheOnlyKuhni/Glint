// The few HTML pages Glint Cloud serves. No scripts; styles are inline.

import { megabytes, type Env, type Upload } from "./index";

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
  textarea, input[type=email] { width: 100%; padding: 8px 10px; border-radius: 8px; border: 1px solid var(--line);
                                background: var(--box); color: var(--text); font: inherit; }
  button { padding: 7px 16px; border: 0; border-radius: 999px; background: var(--accent); color: #fff; font: inherit;
           font-weight: 600; cursor: pointer; }
  button:hover { filter: brightness(0.92); }
  .hint { color: var(--dim); font-weight: normal; }
  .problem { color: #ff8a80 !important; }
  .beta { display: inline-block; margin-left: 4px; padding: 0 6px; border-radius: 999px; border: 1px solid var(--line); font-size: 11px; }
`;

function escape(text: string): string {
  return text.replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]!);
}

function page(title: string, body: string, head = ""): string {
  return `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="robots" content="noindex">
<title>${escape(title)}</title>
${head}
<style>${style}</style>
</head>
<body>
${body}
<footer>Shared with Glint <span class="beta">Cloud Beta</span> · <a href="/terms">Terms</a></footer>
</body>
</html>`;
}

/** The share page: the capture, its name and size, Download and Report. */
export function sharePage(row: Upload, origin: string): string {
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

  const og = [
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
    <div class="meta">${megabytes(row.size)} · expires in ${days} day${days === 1 ? "" : "s"}${report}</div>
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
  <p><a href="https://github.com/TheOnlyKuhni/Glint">Get Glint on GitHub</a></p>
</div></main>`);
}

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
  <p>Glint Cloud stores the files you upload, their names, sizes and view counts, and a hashed form of the network
  address that registered your Mac (to limit abuse). It has no accounts and doesn't track viewers.</p>
  <p>The service is provided as is, without any warranty.</p>
</div>`);
}
