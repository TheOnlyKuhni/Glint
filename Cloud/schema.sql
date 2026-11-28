-- Glint Cloud database (Cloudflare D1). Apply with:
--   npx wrangler d1 execute glint-cloud --remote --file=schema.sql

-- One row per Glint install. The app keeps the token in its Keychain; only its SHA-256 is stored here.
CREATE TABLE IF NOT EXISTS installs (
  id          TEXT PRIMARY KEY,
  token_hash  TEXT NOT NULL UNIQUE,
  ip_hash     TEXT,
  created_at  INTEGER NOT NULL,           -- Unix seconds
  quota_bytes INTEGER NOT NULL,
  used_bytes  INTEGER NOT NULL DEFAULT 0,
  disabled    INTEGER NOT NULL DEFAULT 0  -- 1 = may not upload any more (abuse)
);
CREATE INDEX IF NOT EXISTS installs_ip ON installs (ip_hash, created_at);

-- One row per uploaded file. The file itself is the R2 object named `id`.
CREATE TABLE IF NOT EXISTS uploads (
  id           TEXT PRIMARY KEY,
  install_id   TEXT NOT NULL,
  name         TEXT NOT NULL,
  content_type TEXT NOT NULL,
  size         INTEGER NOT NULL,
  created_at   INTEGER NOT NULL,
  expires_at   INTEGER NOT NULL,
  views        INTEGER NOT NULL DEFAULT 0,
  blocked      INTEGER NOT NULL DEFAULT 0, -- 1 = taken down: the link shows "removed"
  scale        INTEGER NOT NULL DEFAULT 1  -- pixels per point (2 = Retina), so the page shows it at its real size
);
CREATE INDEX IF NOT EXISTS uploads_install ON uploads (install_id, created_at);
CREATE INDEX IF NOT EXISTS uploads_expires ON uploads (expires_at);

-- "Request More Space" from the app (the owner also gets a ping).
CREATE TABLE IF NOT EXISTS space_requests (
  id          INTEGER PRIMARY KEY AUTOINCREMENT,
  install_id  TEXT NOT NULL,
  created_at  INTEGER NOT NULL,
  message     TEXT NOT NULL DEFAULT '',
  used_bytes  INTEGER NOT NULL,
  quota_bytes INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS space_requests_install ON space_requests (install_id, created_at);

-- R2 operations per calendar month ("2026-11"), counted so the service can stop before R2's free tier runs out.
CREATE TABLE IF NOT EXISTS meter (
  month  TEXT PRIMARY KEY,
  writes INTEGER NOT NULL DEFAULT 0,
  reads  INTEGER NOT NULL DEFAULT 0
);

-- Reports sent with the Report link on share pages (the owner gets a ping with Take Down buttons).
CREATE TABLE IF NOT EXISTS reports (
  id         INTEGER PRIMARY KEY AUTOINCREMENT,
  upload_id  TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  reason     TEXT NOT NULL,
  details    TEXT NOT NULL DEFAULT '',
  contact    TEXT NOT NULL DEFAULT '',
  ip_hash    TEXT
);
CREATE INDEX IF NOT EXISTS reports_ip ON reports (ip_hash, created_at);

-- Accounts. An install (above) is an account: the Mac that registered it, plus every device added to it since.
-- Each device has its own token; Macs send it as a Bearer token, browsers keep it in a session cookie.
CREATE TABLE IF NOT EXISTS devices (
  id         TEXT PRIMARY KEY,
  account_id TEXT NOT NULL,              -- installs.id
  token_hash TEXT NOT NULL UNIQUE,
  kind       TEXT NOT NULL,              -- "mac" or "browser"
  name       TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  last_seen  INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS devices_account ON devices (account_id);

-- "Add a Device": a one-time code shown as a QR code in Glint, valid for 10 minutes.
CREATE TABLE IF NOT EXISTS pairings (
  code       TEXT PRIMARY KEY,
  account_id TEXT NOT NULL,
  expires_at INTEGER NOT NULL
);

-- The account's recovery key (only its hash), for when every device is lost.
CREATE TABLE IF NOT EXISTS recovery_keys (
  account_id TEXT PRIMARY KEY,
  key_hash   TEXT NOT NULL UNIQUE,
  created_at INTEGER NOT NULL
);

-- Passkeys for signing in on the web.
CREATE TABLE IF NOT EXISTS passkeys (
  id         TEXT PRIMARY KEY,           -- credential id, base64url
  account_id TEXT NOT NULL,
  public_key TEXT NOT NULL,              -- base64url COSE key
  counter    INTEGER NOT NULL DEFAULT 0,
  transports TEXT NOT NULL DEFAULT '',
  name       TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  last_used  INTEGER
);
CREATE INDEX IF NOT EXISTS passkeys_account ON passkeys (account_id);

-- WebAuthn challenges waiting for their answer (a few minutes).
CREATE TABLE IF NOT EXISTS challenges (
  id         TEXT PRIMARY KEY,
  challenge  TEXT NOT NULL,
  account_id TEXT,
  expires_at INTEGER NOT NULL
);

-- Wrong pairing codes and recovery keys, to slow down guessing.
CREATE TABLE IF NOT EXISTS failures (
  ip_hash    TEXT NOT NULL,
  created_at INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS failures_ip ON failures (ip_hash, created_at);

-- Who can see an upload, when it's not "anyone with the link" (no row = public).
CREATE TABLE IF NOT EXISTS upload_access (
  upload_id     TEXT PRIMARY KEY,
  visibility    TEXT NOT NULL,           -- "private", "password" or "invite"
  password_hash TEXT,                    -- "salt$hash"
  updated_at    INTEGER NOT NULL
);

-- Invite links ("invited people"): each works in the first browser that opens it.
CREATE TABLE IF NOT EXISTS invites (
  id           TEXT PRIMARY KEY,
  upload_id    TEXT NOT NULL,
  token_hash   TEXT NOT NULL UNIQUE,
  label        TEXT NOT NULL DEFAULT '',
  created_at   INTEGER NOT NULL,
  claimed_at   INTEGER,
  claim_hash   TEXT,                     -- the claiming browser's cookie (hashed)
  claimed_name TEXT                      -- "iPhone · Safari"
);
CREATE INDEX IF NOT EXISTS invites_upload ON invites (upload_id);

-- Collections: several uploads behind one link. Who can see one is in upload_access/invites under "c:" + its id.
CREATE TABLE IF NOT EXISTS collections (
  id         TEXT PRIMARY KEY,
  account_id TEXT NOT NULL,
  name       TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  views      INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX IF NOT EXISTS collections_account ON collections (account_id, created_at);

CREATE TABLE IF NOT EXISTS collection_items (
  collection_id TEXT NOT NULL,
  upload_id     TEXT NOT NULL,
  added_at      INTEGER NOT NULL,
  PRIMARY KEY (collection_id, upload_id)
);
CREATE INDEX IF NOT EXISTS collection_items_upload ON collection_items (upload_id);

-- The text Glint found in an uploaded screenshot, for searching the library (`GET /v1/uploads?q=`).
CREATE TABLE IF NOT EXISTS upload_text (
  upload_id TEXT PRIMARY KEY,
  text      TEXT NOT NULL
);
