CREATE TABLE IF NOT EXISTS area (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    workspace TEXT NOT NULL REFERENCES workspace,
    name TEXT NOT NULL COLLATE NOCASE,
    UNIQUE(workspace, name),
    UNIQUE(workspace, id)
);
CREATE TABLE IF NOT EXISTS topic_area (
    topic INTEGER PRIMARY KEY,
    workspace TEXT NOT NULL,
    area_id INTEGER NOT NULL,
    FOREIGN KEY(workspace, topic) REFERENCES topic(workspace, id),
    FOREIGN KEY(workspace, area_id) REFERENCES area(workspace, id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS topic_parent ON topic(parent);
-- Only roots store assignments. A move changes the location of the whole subtree.
CREATE VIEW IF NOT EXISTS located_topic AS
WITH RECURSIVE tree(id, area_id) AS (
    SELECT t.id, a.area_id FROM topic t LEFT JOIN topic_area a ON t.id=a.topic
    WHERE t.parent IS NULL
    UNION ALL
    SELECT t.id, tree.area_id FROM topic t JOIN tree ON t.parent=tree.id
)
SELECT t.*, tree.area_id, a.name AS area
FROM topic t JOIN tree ON t.id=tree.id LEFT JOIN area a ON a.id=tree.area_id;
