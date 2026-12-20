CREATE TABLE IF NOT EXISTS conversation (
    id INTEGER PRIMARY KEY,
    workspace TEXT NOT NULL,
    topic INTEGER NOT NULL,
    assistant TEXT NOT NULL CHECK(assistant IN ('codex','claude')),
    directory TEXT NOT NULL,
    session_id TEXT NOT NULL,
    last_used TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
    FOREIGN KEY(workspace,topic) REFERENCES topic(workspace,id),
    UNIQUE(assistant,session_id)
);
CREATE INDEX IF NOT EXISTS topic_conversations ON conversation(workspace,topic,last_used);
