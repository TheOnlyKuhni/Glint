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
