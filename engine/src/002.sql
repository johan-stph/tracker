CREATE TABLE area(
 id TEXT PRIMARY KEY NOT NULL, workspace TEXT NOT NULL REFERENCES workspace,
 name TEXT NOT NULL COLLATE NOCASE, parent TEXT,
 UNIQUE(workspace,id), FOREIGN KEY(workspace,parent) REFERENCES area(workspace,id)
);
CREATE UNIQUE INDEX siblings ON area(workspace,ifnull(parent,''),name);
CREATE INDEX area_parent ON area(parent);
CREATE VIEW area_tree AS
WITH RECURSIVE tree(id,workspace,name,parent,path,depth) AS (
 SELECT id,workspace,name,parent,name,0 FROM area WHERE parent IS NULL
 UNION ALL
 SELECT a.id,a.workspace,a.name,a.parent,t.path||' / '||a.name,t.depth+1
 FROM area a JOIN tree t ON t.id=a.parent
) SELECT * FROM tree;
CREATE TABLE topic(
 id TEXT PRIMARY KEY NOT NULL, workspace TEXT NOT NULL REFERENCES workspace,
 title TEXT NOT NULL, area_id TEXT, handover TEXT NOT NULL DEFAULT '',
 revision INTEGER NOT NULL DEFAULT 0,
 created_at TEXT DEFAULT CURRENT_TIMESTAMP, updated_at TEXT DEFAULT CURRENT_TIMESTAMP,
 retired_at TEXT, reason TEXT, UNIQUE(workspace,id),
 FOREIGN KEY(workspace,area_id) REFERENCES area(workspace,id)
);
CREATE VIEW located_topic AS SELECT t.*,a.path AS area
 FROM topic t LEFT JOIN area_tree a ON t.area_id=a.id;
CREATE TABLE legacy_topic(id TEXT PRIMARY KEY REFERENCES topic, old_id INTEGER UNIQUE NOT NULL);
CREATE TABLE handover_history (
 workspace TEXT NOT NULL, topic TEXT NOT NULL, revision INTEGER NOT NULL,
 handover TEXT NOT NULL, replaced_at TEXT DEFAULT CURRENT_TIMESTAMP,
 PRIMARY KEY(topic, revision), FOREIGN KEY(workspace,topic) REFERENCES topic(workspace,id));
CREATE TABLE item(
 id TEXT PRIMARY KEY NOT NULL, workspace TEXT NOT NULL REFERENCES workspace,
 topic TEXT, kind TEXT NOT NULL, value TEXT NOT NULL, annotation TEXT NOT NULL,
 created_at TEXT DEFAULT CURRENT_TIMESTAMP, retired_at TEXT,
 FOREIGN KEY(workspace,topic) REFERENCES topic(workspace,id)
);
CREATE INDEX item_lookup ON item(workspace,topic);
CREATE TABLE edge(
 workspace TEXT NOT NULL, source TEXT NOT NULL, kind TEXT NOT NULL, target TEXT NOT NULL,
 PRIMARY KEY(source,kind,target), CHECK(source<>target),
 FOREIGN KEY(workspace,source) REFERENCES topic(workspace,id),
 FOREIGN KEY(workspace,target) REFERENCES topic(workspace,id)
);
CREATE TABLE proposal(
 id TEXT PRIMARY KEY NOT NULL, workspace TEXT NOT NULL, topic TEXT NOT NULL,
 kind TEXT NOT NULL, value TEXT NOT NULL, annotation TEXT NOT NULL,
 revision INTEGER NOT NULL, status TEXT DEFAULT 'pending',
 created_at TEXT DEFAULT CURRENT_TIMESTAMP, reviewed_at TEXT,
 FOREIGN KEY(workspace,topic) REFERENCES topic(workspace,id)
);
CREATE TABLE IF NOT EXISTS inbox (
    id TEXT PRIMARY KEY NOT NULL,
    workspace TEXT NOT NULL REFERENCES workspace,
    kind TEXT NOT NULL CHECK(kind IN ('note','ref')),
    value TEXT NOT NULL,
    annotation TEXT NOT NULL,
    created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
    archived_at TEXT,
    topic TEXT,
    FOREIGN KEY(workspace,topic) REFERENCES topic(workspace,id),
    CHECK(topic IS NULL OR archived_at IS NULL)
);
CREATE UNIQUE INDEX IF NOT EXISTS inbox_reference ON inbox(workspace,value) WHERE kind='ref';
CREATE INDEX IF NOT EXISTS inbox_queue ON inbox(workspace,topic,archived_at,id);
CREATE TABLE IF NOT EXISTS conversation (
    id TEXT PRIMARY KEY NOT NULL,
    workspace TEXT NOT NULL,
    topic TEXT NOT NULL,
    assistant TEXT NOT NULL CHECK(assistant IN ('codex','claude')),
    directory TEXT NOT NULL,
    session_id TEXT NOT NULL,
    last_used TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
    FOREIGN KEY(workspace,topic) REFERENCES topic(workspace,id),
    UNIQUE(assistant,session_id)
);
CREATE INDEX IF NOT EXISTS topic_conversations ON conversation(workspace,topic,last_used);
