CREATE TABLE workspace(name TEXT PRIMARY KEY);
INSERT INTO workspace VALUES('other');
CREATE TABLE topic(
 id INTEGER PRIMARY KEY, workspace TEXT NOT NULL REFERENCES workspace,
 title TEXT NOT NULL, parent INTEGER, handover TEXT NOT NULL DEFAULT '',
 revision INTEGER NOT NULL DEFAULT 0,
 created_at TEXT DEFAULT CURRENT_TIMESTAMP, updated_at TEXT DEFAULT CURRENT_TIMESTAMP,
 retired_at TEXT, reason TEXT, UNIQUE(workspace,id),
 FOREIGN KEY(workspace,parent) REFERENCES topic(workspace,id)
);
CREATE TABLE item(
 id INTEGER PRIMARY KEY, workspace TEXT NOT NULL REFERENCES workspace,
 topic INTEGER, kind TEXT NOT NULL, value TEXT NOT NULL, annotation TEXT NOT NULL,
 created_at TEXT DEFAULT CURRENT_TIMESTAMP, retired_at TEXT,
 FOREIGN KEY(workspace,topic) REFERENCES topic(workspace,id)
);
CREATE INDEX item_lookup ON item(workspace,topic);
CREATE TABLE edge(
 workspace TEXT NOT NULL, source INTEGER NOT NULL, kind TEXT NOT NULL, target INTEGER NOT NULL,
 PRIMARY KEY(source,kind,target), CHECK(source<>target),
 FOREIGN KEY(workspace,source) REFERENCES topic(workspace,id),
 FOREIGN KEY(workspace,target) REFERENCES topic(workspace,id)
);
CREATE TABLE proposal(
 id INTEGER PRIMARY KEY, workspace TEXT NOT NULL, topic INTEGER NOT NULL,
 kind TEXT NOT NULL, value TEXT NOT NULL, annotation TEXT NOT NULL,
 revision INTEGER NOT NULL, status TEXT DEFAULT 'pending',
 created_at TEXT DEFAULT CURRENT_TIMESTAMP, reviewed_at TEXT,
 FOREIGN KEY(workspace,topic) REFERENCES topic(workspace,id)
);
PRAGMA user_version=1;
