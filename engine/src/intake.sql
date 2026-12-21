CREATE TABLE IF NOT EXISTS intake(
 id TEXT PRIMARY KEY NOT NULL, original TEXT NOT NULL, subject TEXT NOT NULL,
 scopes TEXT NOT NULL, suggestion TEXT NOT NULL DEFAULT '', failure TEXT NOT NULL DEFAULT '',
 created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP, archived_at TEXT,
 workspace TEXT, topic TEXT, FOREIGN KEY(workspace,topic) REFERENCES topic(workspace,id)
);
CREATE TABLE IF NOT EXISTS person(
 id TEXT PRIMARY KEY NOT NULL, name TEXT NOT NULL, emails TEXT NOT NULL,
 language TEXT NOT NULL, greeting TEXT NOT NULL, notes TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS affiliation(
 person TEXT NOT NULL REFERENCES person ON DELETE CASCADE,
 workspace TEXT NOT NULL REFERENCES workspace, area TEXT, topic TEXT, role TEXT NOT NULL,
 CHECK(area IS NULL OR topic IS NULL),
 FOREIGN KEY(workspace,area) REFERENCES area(workspace,id) ON DELETE CASCADE,
 FOREIGN KEY(workspace,topic) REFERENCES topic(workspace,id) ON DELETE CASCADE
);
CREATE UNIQUE INDEX IF NOT EXISTS affiliation_scope
 ON affiliation(person,workspace,ifnull(area,''),ifnull(topic,''));
