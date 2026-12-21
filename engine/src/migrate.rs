use crate::{Db, new_id};
use anyhow::{Result, ensure};

pub(super) fn batch(db: &Db, sql: &str) -> Result<()> {
    for stmt in sql.split(';').filter(|s| !s.trim().is_empty()) {
        db.query(stmt, &[])?;
    }
    Ok(())
}

// The caller holds an immediate transaction for the whole upgrade.
pub fn install(db: &Db, version: i64) -> Result<()> {
    if version == 1 {
        batch(
            db,
            concat!(
                include_str!("inbox.sql"),
                include_str!("areas.sql"),
                include_str!("sessions.sql")
            ),
        )?;
        batch(db,"CREATE TABLE IF NOT EXISTS handover_history(workspace,topic,revision,handover,replaced_at);
        DROP TRIGGER IF EXISTS save_handover;
        DROP VIEW located_topic;
        DROP INDEX item_lookup;
        DROP INDEX inbox_reference;
        DROP INDEX inbox_queue;
        DROP INDEX topic_conversations")?;
        for table in [
            "topic",
            "area",
            "item",
            "proposal",
            "inbox",
            "conversation",
            "edge",
            "topic_area",
            "handover_history",
        ] {
            db.query(&format!("alter table {table} rename to old_{table}"), &[])?;
            if matches!(table, "edge" | "topic_area" | "handover_history") {
                continue;
            }
            db.query(
                &format!("alter table old_{table} add column uuid text"),
                &[],
            )?;
            for row in db.query(&format!("select id from old_{table} order by id"), &[])? {
                db.query(
                    &format!("update old_{table} set uuid=? where id=?"),
                    &[&new_id(), &row["id"].to_string()],
                )?;
            }
        }
    } else {
        batch(
            db,
            "CREATE TABLE workspace(name TEXT PRIMARY KEY); INSERT INTO workspace VALUES('other')",
        )?;
    }
    batch(db, include_str!("002.sql"))?;
    if version == 1 {
        copy_v1(db)?;
    }
    db.query(
        "CREATE TRIGGER save_handover BEFORE UPDATE OF handover ON topic
        WHEN old.handover <> '' AND old.handover <> new.handover
        BEGIN INSERT INTO handover_history(workspace,topic,revision,handover)
        VALUES(old.workspace,old.id,old.revision,old.handover); END",
        &[],
    )?;
    ensure!(
        db.query("pragma foreign_key_check", &[])?.is_empty(),
        "invalid references after migration"
    );
    db.query("pragma user_version=2", &[])?;
    Ok(())
}

fn copy_v1(db: &Db) -> Result<()> {
    batch(
        db,
        "INSERT INTO area SELECT uuid,workspace,name,NULL FROM old_area;
    ALTER TABLE old_topic ADD COLUMN folder TEXT;
    CREATE INDEX old_children ON old_topic(parent)",
    )?;
    // Walk roots first. Retain the original parent as a retired record in
    // its new area so context, references, sessions and history stay together.
    let rows = db.query(
        "with recursive tree(id,depth) as (
        select id,0 from old_topic where parent is null union all
        select c.id,p.depth+1 from old_topic c join tree p on c.parent=p.id
    ) select t.id,t.workspace,t.title,t.parent,a.uuid as root from tree
    join old_topic t on t.id=tree.id left join old_topic_area ta on ta.topic=t.id
    left join old_area a on a.id=ta.area_id
    where exists(select 1 from old_topic where parent=t.id) order by depth,t.id",
        &[],
    )?;
    for row in rows {
        let w = row["workspace"].as_str().unwrap();
        let parent = if row["parent"].is_null() {
            row["root"].as_str().unwrap_or("").to_owned()
        } else {
            db.one(
                "select folder from old_topic where id=?",
                &[&row["parent"].to_string()],
            )?["folder"]
                .as_str()
                .unwrap()
                .to_owned()
        };
        let id = new_id();
        let base = row["title"]
            .as_str()
            .unwrap()
            .split_whitespace()
            .collect::<Vec<_>>()
            .join(" ");
        let mut name = base.clone();
        let mut n = 1;
        while name.eq_ignore_ascii_case("Uncategorized")
            || !db
                .query(
                    "select id from area where workspace=? and parent is nullif(?,'') and name=?",
                    &[w, &parent, &name],
                )?
                .is_empty()
        {
            n += 1;
            name = format!("{base} ({n})");
        }
        db.query(
            "insert into area values(?,?,?,nullif(?,''))",
            &[&id, w, &name, &parent],
        )?;
        db.query(
            "update old_topic set folder=? where id=?",
            &[&id, &row["id"].to_string()],
        )?;
    }
    batch(db, include_str!("copy_v1.sql"))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::Store;

    #[test]
    fn migrate_nested_topics_and_reopen() -> Result<()> {
        let home = std::env::temp_dir().join(new_id());
        let files = home.join("workspaces/other/topics/3/findings");
        std::fs::create_dir_all(&files)?;
        std::fs::write(files.join("report.md"), "test")?;
        let db = Db::open(home.join("tracker.db").to_str().unwrap())?;
        batch(
            &db,
            concat!(
                include_str!("001.sql"),
                include_str!("inbox.sql"),
                include_str!("areas.sql"),
                include_str!("sessions.sql")
            ),
        )?;
        batch(&db,"INSERT INTO area VALUES(1,'other','Design');
          INSERT INTO topic(id,workspace,title,parent) VALUES(1,'other','UI',NULL),(2,'other','Theme',1),(3,'other','Contrast',2),(4,'other','UI',NULL),(5,'other','Test',4);
          INSERT INTO topic_area VALUES(1,'other',1),(4,'other',1);
          INSERT INTO item VALUES(1,'other',1,'note','Keep me','','today',NULL);
          INSERT INTO proposal(id,workspace,topic,kind,value,annotation,revision) VALUES(1,'other',1,'retire-item','1','',0);
          INSERT INTO edge VALUES('other',3,'related',1);
          CREATE TABLE handover_history(workspace,topic,revision,handover,replaced_at);
          INSERT INTO handover_history VALUES('other',1,1,'history','today');
          INSERT INTO inbox VALUES(1,'other','note','Filed','','today',NULL,3);
          INSERT INTO conversation VALUES(1,'other',3,'codex','/tmp','saved','today')")?;
        drop(db);
        let store = Store::open(home.clone())?;
        let s = store.session("other")?;
        let list = s.list(false)?;
        assert_eq!(list.as_array().unwrap().len(), 2);
        let leaf = &list[1];
        assert_eq!(leaf["area"], "Design / UI / Theme");
        assert_eq!(list[0]["area"], "Design / UI (2)");
        let id = leaf["id"].as_str().unwrap();
        let data = s.context(id, false)?;
        assert_eq!(data["local"]["files"][0], "report.md");
        assert_eq!(s.conversations(id)?[0]["session_id"], "saved");
        let parent = s.context(data["connections"][0]["id"].as_str().unwrap(), true)?;
        assert!(parent["topic"]["retired_at"].is_string());
        assert_eq!(parent["handovers"][0]["handover"], "history");
        assert_eq!(parent["local"]["items"][0]["value"], "Keep me");
        assert_eq!(
            parent["pending"][0]["value"],
            parent["local"]["items"][0]["id"]
        );
        drop(store);
        assert_eq!(
            Store::open(home.clone())?.session("other")?.list(false)?,
            list
        );
        std::fs::remove_dir_all(home)?;
        Ok(())
    }
}
