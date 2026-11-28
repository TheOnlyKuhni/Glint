# Glint Cloud (Beta)

The share-link service behind Glint's link button: a Cloudflare Worker that stores uploads in R2, keeps their
details in D1 and serves them as share pages. It runs on Cloudflare's free plan.

- **Accounts without email or passwords.** Each Mac registers once and gets a token (kept in its Keychain; only a hash
  is stored); that Mac is the account. More devices join it: "Add a Device" in Glint makes a one-time code (and a QR
  code, valid 10 minutes) that signs a browser in to the web library or lets another Mac join. Browsers can add
  passkeys to sign in again; a recovery key (shown once in Glint) gets the account back when every device is lost.
- **Fixed quota per install** (`QUOTA_BYTES`, 500 MB). The app checks before sending; the Worker enforces it.
- **Uploads expire** after `KEEP_DAYS` (30). A daily cron trigger deletes them and gives the space back.
- **Only Glint's formats** (PNG, JPEG, HEIC, TIFF, GIF, MP4, MOV), never HTML or SVG, and served with `nosniff`.
- **Abuse controls:** file size cap, uploads per hour, registrations per IP per day, a Report link, the
  `UPLOADS_ENABLED` kill switch, and per-upload / per-install blocking (below).

| Route | What it does |
|---|---|
| `POST /v1/register` | New install token |
| `GET /v1/usage` | Storage used, quota, number of uploads, limits |
| `POST /v1/uploads` | Upload; headers `X-Glint-Filename` (percent-encoded) and `X-Glint-Scale` (2 = Retina) |
| `GET /v1/uploads/<id>/file` | The file for its owner (Glint's library window), whatever its access |
| `DELETE /v1/uploads/<id>` | Delete one upload |
| `GET /v1/uploads` | This install's uploads (Settings › Cloud › Uploads); `?q=` only those whose name or text has every word |
| `PUT /v1/uploads/<id>/text` | The text Glint found in the upload (`text`), for searching |
| `DELETE /v1/uploads` | Delete all of this install's uploads |
| `POST /v1/space-request` | "Request More Space": recorded and pinged to the owner |
| `GET /<id>` | Share page (preview tags for Slack, iMessage…) |
| `GET /<id>.<ext>` | The file, with range requests; `?download` saves it |
| `GET /v1/account` | Devices, passkey count, whether there's a recovery key |
| `POST /v1/account/pairing` | One-time code + QR URL for "Add a Device" |
| `POST /v1/account/recovery-key` | New recovery key (the old one stops working) |
| `POST /v1/account/join` | This Mac joins another account (`code` or `recoveryKey`); its uploads move along |
| `DELETE /v1/account/devices/<id>` | Signs a device out |
| `GET, PUT /v1/uploads/<id>/access` | Who can see an upload: `public`, `private`, `password` (with `password`), `invite` |
| `POST /v1/uploads/<id>/invites`, `DELETE …/invites/<invite>` | Invite links (each works in the first browser that opens it) |
| `POST /<id>/unlock`, `GET /<id>/invite/<token>` | A viewer's password form and invite links |
| `GET, POST /v1/collections`, `GET, PUT, DELETE /v1/collections/<id>` | Collections: list, make (`name`, `uploadIDs`), rename, delete |
| `POST /v1/collections/<id>/items`, `DELETE …/items/<upload>` | Add uploads to a collection, take one out |
| `GET /c/<id>`, `/c/<id>/<upload>[.<ext>]` | A collection's page, one of its files, the file itself (its own who-can-see) |
| `GET /library`, `/login`, `/pair[/<code>]` | Web library (works on phones), sign-in (passkey or recovery key), pairing |
| `GET, POST /<id>/report` | Report form; reports are pinged to the owner with Take Down buttons |
| `POST /admin/takedown/<id>[?block]` | Owner only (`ADMIN_TOKEN`): removes a file, `block` also stops its Mac uploading |
| `GET /terms` | The beta's terms |

## Set up

You need a Cloudflare account (free; R2 asks for a payment method on file but the free tier covers 10 GB).

```bash
cd Cloud
npm install
npx wrangler login
npx wrangler r2 bucket create glint-cloud-files
npx wrangler d1 create glint-cloud          # put the printed database_id into wrangler.toml
npm run db:remote                            # creates the tables
npx wrangler secret put IP_SALT             # any long random string
npx wrangler secret put REPORT_EMAIL        # contact address in the terms
npx wrangler secret put NOTIFY_URL          # https://ntfy.sh/<secret topic>: pings for reports and space requests
npx wrangler secret put ADMIN_TOKEN         # any long random string: the Take Down buttons in report pings
npm run deploy
```

Subscribe to the ntfy topic in the ntfy app to get the pings. A report ping has Open, Take down and Take down + block
Mac buttons.
Read the terms in `src/pages.ts` and adjust them to where you live (for example the EU's Digital Services Act).

Then point the app at it: set `GlintCloudURL` in `Config/Info.plist` to the Worker's address (the
`https://glint-cloud.<you>.workers.dev` that `deploy` prints, or a custom domain). With the key empty, Glint hides
everything about Glint Cloud. Links always use this address, so pick the final one before the first release: a
custom domain can move to another host later without breaking links.

In the Cloudflare dashboard, set a **budget alert** and turn on **CSAM Scanning Tool** (Caching → Configuration)
once the Worker is on a custom domain.

## Run it on this Mac

```bash
npm run db:local
npx wrangler dev --local --test-scheduled --var QUOTA_BYTES:3000 --var MAX_FILE_BYTES:2500 --var ADMIN_TOKEN:test
BASE=http://localhost:8787 npm run smoke   # in another terminal
BASE=http://localhost:8787 test/accounts.sh
BASE=http://localhost:8787 test/access.sh       # start the Worker with --var REGISTRATIONS_PER_IP_PER_DAY:50
BASE=http://localhost:8787 test/collections.sh  # the same
```

To try the Debug app against it: `defaults write com.philippk.glint cloud.serverURL http://localhost:8787`, then
`glint://debug-upload?path=<file>` or the link button on a Quick Access card. Remove the override afterwards
(`defaults delete com.philippk.glint cloud.serverURL`), as release builds read the same setting.
`curl "http://localhost:8787/__scheduled?cron=17+3+*+*+*"` runs the expiry clean-up.

## Moderation

```bash
# Take one upload down (its link shows "removed") and delete the file; add ?block to also stop its Mac uploading.
# (The Take down buttons in a report ping do the same.)
curl -X POST -H "Authorization: Bearer $ADMIN_TOKEN" https://<worker>/admin/takedown/<id>
# Recent reports:
npx wrangler d1 execute glint-cloud --remote --command "SELECT * FROM reports ORDER BY created_at DESC LIMIT 20"
# Stop an install from uploading:
npx wrangler d1 execute glint-cloud --remote --command "UPDATE installs SET disabled = 1 WHERE id = (SELECT install_id FROM uploads WHERE id = '<id>')"
# Pause all new uploads: set UPLOADS_ENABLED = "false" in wrangler.toml and deploy.
```
