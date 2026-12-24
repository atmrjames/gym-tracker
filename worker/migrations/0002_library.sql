-- The app's library for Claude (James, 18 Dec): exercises and equipment by uid, planned days by date, settings by name.
CREATE TABLE library (
  kind TEXT NOT NULL,
  key TEXT NOT NULL,
  doc TEXT NOT NULL,
  deleted INTEGER NOT NULL DEFAULT 0,
  updated_at TEXT NOT NULL,
  PRIMARY KEY (kind, key)
);
