CREATE TABLE IF NOT EXISTS inbox (
    id INTEGER PRIMARY KEY,
    workspace TEXT NOT NULL REFERENCES workspace,
    kind TEXT NOT NULL CHECK(kind IN ('note','ref')),
    value TEXT NOT NULL,
    annotation TEXT NOT NULL,
    created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
    archived_at TEXT,
    topic INTEGER,
    FOREIGN KEY(workspace,topic) REFERENCES topic(workspace,id),
    CHECK(topic IS NULL OR archived_at IS NULL)
);
CREATE UNIQUE INDEX IF NOT EXISTS inbox_reference ON inbox(workspace,value) WHERE kind='ref';
CREATE INDEX IF NOT EXISTS inbox_queue ON inbox(workspace,topic,archived_at,id);
