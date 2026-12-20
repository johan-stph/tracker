//! Workspace-scoped operations shared by the CLI and stdio server.
mod areas;
mod db;
mod inbox;
mod sessions;
use anyhow::{Context, Result, bail, ensure};
use db::Db;
use serde_json::{Value, json};
use std::{env, fs, path::PathBuf};

pub struct Store {
    db: Db,
    root: PathBuf,
}
pub struct Session<'a> {
    store: &'a Store,
    workspace: &'a str,
}
pub fn home() -> Result<PathBuf> {
    if let Some(p) = env::var_os("TRACKER_HOME") {
        ensure!(!p.is_empty(), "empty TRACKER_HOME");
        return Ok(p.into());
    }
    Ok(PathBuf::from(env::var("HOME")?).join(".tracker"))
}
fn valid(name: &str) -> Result<()> {
    ensure!(
        !name.is_empty()
            && name
                .bytes()
                .all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_')
            && !name.starts_with('-'),
        "use letters, digits, underscores or hyphens"
    );
    Ok(())
}
impl Store {
    pub fn open(root: PathBuf) -> Result<Self> {
        let mut builder = fs::DirBuilder::new();
        #[cfg(unix)]
        {
            use std::os::unix::fs::DirBuilderExt;
            builder.mode(0o700);
        }
        builder.recursive(true).create(&root)?;
        let root = root.canonicalize()?;
        let db = Db::open(root.join("tracker.db").to_str().context("invalid path")?)?;
        db.query("PRAGMA foreign_keys=ON", &[])?;
        // Switching journal mode on first open can return BUSY without
        // invoking SQLite's busy handler when another opener holds a read lock.
        for attempt in 0..=8 {
            match db.one("PRAGMA journal_mode=WAL", &[]) {
                Ok(row) => {
                    ensure!(row["journal_mode"] == "wal", "WAL unavailable");
                    break;
                }
                Err(e) if attempt < 8 && e.to_string() == "database is locked" => {
                    std::thread::sleep(std::time::Duration::from_millis(5 << attempt))
                }
                Err(e) => return Err(e),
            }
        }
        let s = Self { db, root };
        s.transaction(|| {
            match s.db.one("pragma user_version", &[])?["user_version"].as_i64() {
                Some(0) => {
                    for stmt in include_str!("001.sql")
                        .split(';')
                        .filter(|s| !s.trim().is_empty())
                    {
                        s.db.query(stmt, &[])?;
                    }
                }
                Some(1) => (),
                _ => bail!("unsupported schema version"),
            }
            // A trigger also preserves changes made by older desktop and CLI builds.
            s.db.query(
                "CREATE TABLE IF NOT EXISTS handover_history (
                workspace TEXT NOT NULL, topic INTEGER NOT NULL, revision INTEGER NOT NULL,
                handover TEXT NOT NULL, replaced_at TEXT DEFAULT CURRENT_TIMESTAMP,
                PRIMARY KEY(topic, revision),
                FOREIGN KEY(workspace,topic) REFERENCES topic(workspace,id))",
                &[],
            )?;
            s.db.query(
                "CREATE TRIGGER IF NOT EXISTS save_handover BEFORE UPDATE OF handover ON topic
                WHEN old.handover <> '' AND old.handover <> new.handover
                BEGIN
                  INSERT INTO handover_history(workspace,topic,revision,handover)
                  VALUES(old.workspace,old.id,old.revision,old.handover);
                END",
                &[],
            )?;
            // Additive extension: existing v1 clients can still open the store.
            for stmt in concat!(
                include_str!("inbox.sql"),
                "\n",
                include_str!("areas.sql"),
                "\n",
                include_str!("sessions.sql")
            )
            .split(';')
            .filter(|s| !s.trim().is_empty())
            {
                s.db.query(stmt, &[])?;
            }
            Ok(())
        })?;
        Ok(s)
    }
    fn transaction<T>(&self, f: impl FnOnce() -> Result<T>) -> Result<T> {
        self.with_transaction("begin immediate", f)
    }
    pub fn data_version(&self) -> Result<i64> {
        self.db.one("pragma data_version", &[])?["data_version"]
            .as_i64()
            .context("missing SQLite data version")
    }
    fn with_transaction<T>(&self, begin: &str, f: impl FnOnce() -> Result<T>) -> Result<T> {
        self.db.query(begin, &[])?;
        let result = f().and_then(|v| {
            self.db.query("commit", &[])?;
            Ok(v)
        });
        if result.is_err() {
            self.db.query("rollback", &[])?;
        }
        result
    }
    pub fn create_workspace(&self, name: &str) -> Result<Value> {
        valid(name)?;
        ensure!(
            name == name.to_ascii_lowercase(),
            "use lowercase workspace names"
        );
        self.db
            .one("insert into workspace values(?) returning *", &[name])
    }
    pub fn workspaces(&self) -> Result<Value> {
        Ok(json!(
            self.db
                .query("select * from workspace order by name", &[])?
        ))
    }
    pub fn session<'a>(&'a self, w: &'a str) -> Result<Session<'a>> {
        self.db
            .one("select name from workspace where name=?", &[w])
            .context("unknown workspace")?;
        Ok(Session {
            store: self,
            workspace: w,
        })
    }
    pub fn backup(&self, dest: PathBuf) -> Result<Value> {
        fs::create_dir(&dest)?;
        let dest = dest.canonicalize()?;
        ensure!(
            !dest.starts_with(&self.root),
            "choose a new directory outside tracker home"
        );
        self.db.query(
            "vacuum into ?",
            &[dest
                .join("tracker.db")
                .to_str()
                .context("invalid backup path")?],
        )?;
        fn copy(a: PathBuf, b: PathBuf) -> Result<()> {
            fs::create_dir(&b)?;
            for e in fs::read_dir(a)? {
                let e = e?;
                let t = e.file_type()?;
                if t.is_dir() {
                    copy(e.path(), b.join(e.file_name()))?;
                } else if t.is_file() {
                    fs::copy(e.path(), b.join(e.file_name()))?;
                }
            }
            Ok(())
        }
        let files = self.root.join("workspaces");
        if files.exists() {
            copy(files, dest.join("workspaces"))?;
        }
        Ok(json!({"backup":dest}))
    }
}
pub fn ticket_key(s: &str) -> &str {
    let base = s
        .split(['?', '#'])
        .next()
        .unwrap_or(s)
        .trim_end_matches('/');
    if let Some((_, key)) = base.rsplit_once("/browse/") {
        return key;
    }
    s
}
impl Session<'_> {
    fn db(&self) -> &Db {
        &self.store.db
    }
    /// One consistent, workspace-scoped view without creating findings directories.
    pub fn snapshot(&self) -> Result<Value> {
        self.store.with_transaction("begin", || {
            let w = &[self.workspace];
            Ok(json!({
                "workspace": self.workspace,
                "areas": self.areas()?,
                "conversations": self.conversations("")?,
                "topics": self.db().query("select * from located_topic where workspace=? order by updated_at desc,id desc", w)?,
                "items": self.db().query("select * from item where workspace=? and retired_at is null order by id desc", w)?,
                "pending": self.pending("")?,
                "deleted": self.db().query("select * from item where workspace=? and retired_at is not null order by retired_at desc,id desc", w)?,
                "handovers": self.db().query("select * from handover_history where workspace=? order by revision desc",w)?,

                "edges": self.db().query("select * from edge where workspace=?", w)?,
                "inbox": self.inbox(false)?,
                "archived": self.inbox(true)?,
            }))
        })
    }

    pub fn rename(&self, id: &str, title: &str) -> Result<Value> {
        ensure!(!title.trim().is_empty(), "empty title");
        self.db().one(
            "update topic set title=?,updated_at=current_timestamp where workspace=? and id=? returning *",
            &[title, self.workspace, id],
        )
    }

    pub fn edit_handover(&self, id: &str, revision: &str, value: &str) -> Result<Value> {
        self.store.transaction(|| {
            ensure!(
                self.topic(id)?["revision"]
                    == revision.parse::<u64>().context("invalid revision")?,
                "handover changed. Copy your draft, cancel and refresh before editing again"
            );
            self.write_handover(id, value)
        })
    }

    fn write_handover(&self, id: &str, value: &str) -> Result<Value> {
        self.db().one("update topic set handover=?,revision=revision+1,updated_at=current_timestamp where workspace=? and id=? returning *",&[value,self.workspace,id])
    }

    pub fn edit_item(&self, id: &str, item: &str, value: &str, annotation: &str) -> Result<Value> {
        ensure!(!value.trim().is_empty(), "empty value");
        self.store.transaction(||{
            let result=self.db().one("update item set value=?,annotation=? where workspace=? and topic is nullif(?,'') and id=? and retired_at is null returning *",&[value,annotation,self.workspace,id,item])?;
            self.touch(id)?;
            Ok(result)
        })
    }

    pub fn restore_item(&self, id: &str, item: &str) -> Result<Value> {
        self.store.transaction(||{
            let result=self.db().one("update item set retired_at=null where workspace=? and topic is nullif(?,'') and id=? and retired_at is not null returning *",&[self.workspace,id,item])?;
            self.touch(id)?;
            Ok(result)
        })
    }

    fn touch(&self, id: &str) -> Result<()> {
        self.db().query(
            "update topic set updated_at=current_timestamp where workspace=? and id=?",
            &[self.workspace, id],
        )?;
        Ok(())
    }

    pub fn list(&self, all: bool) -> Result<Value> {
        Ok(json!(self.db().query("select id,title,parent,area_id,area,updated_at,retired_at from located_topic where workspace=? and (retired_at is null or ?='yes') order by updated_at desc,id desc",&[self.workspace,if all{"yes"}else{"no"}])?))
    }
    pub fn search(&self, q: &str, global: bool) -> Result<Value> {
        ensure!(!q.trim().is_empty(), "empty search");
        Ok(json!(self.db().query("select distinct t.workspace,t.id,t.title,t.retired_at,t.parent,t.area_id,t.area from located_topic t
 left join item i on i.workspace=t.workspace and i.topic=t.id and i.retired_at is null
 where (t.workspace=?1 or ?2='yes') and
 (instr(lower(t.title||char(10)||t.handover||char(10)||coalesce(t.area,'')),lower(?3))>0 or instr(lower(i.value||char(10)||i.annotation),lower(?3))>0)
 order by t.workspace,t.id",&[self.workspace,if global{"yes"}else{"no"},ticket_key(q)])?))
    }
    pub fn matches(&self, pointer: &str) -> Result<Vec<Value>> {
        let rows=self.db().query("select distinct t.id,t.title,t.retired_at,i.value from topic t join item i on t.id=i.topic where t.workspace=? and i.kind='ref' and i.retired_at is null order by t.id",&[self.workspace])?;
        let mut found: Vec<_> = rows
            .into_iter()
            .filter(|r| {
                ticket_key(r["value"].as_str().unwrap()).eq_ignore_ascii_case(ticket_key(pointer))
            })
            .collect();
        found.dedup_by_key(|r| r["id"].as_i64());
        Ok(found)
    }
    pub fn track(&self, pointer: &str, title: &str) -> Result<Value> {
        self.store.transaction(|| {
            let found = self.matches(pointer)?;
            if found.is_empty() {
                let t = self.create(title, "")?;
                self.add(&t["id"].to_string(), "ref", pointer, "")?;
                Ok(json!({"created":true,"matches":[t]}))
            } else {
                Ok(json!({"created":false,"matches":found}))
            }
        })
    }
    pub fn create(&self, title: &str, parent: &str) -> Result<Value> {
        ensure!(!title.trim().is_empty(), "empty title");
        if !parent.is_empty() {
            self.topic(parent)?;
        }
        self.db().one(
            "insert into topic(workspace,title,parent) values(?,?,nullif(?,'')) returning *",
            &[self.workspace, title, parent],
        )
    }
    fn topic(&self, id: &str) -> Result<Value> {
        id.parse::<u64>().context("expected numeric topic ID")?;
        self.db().one(
            "select * from located_topic where workspace=? and id=?",
            &[self.workspace, id],
        )
    }
    pub fn lifecycle(&self, id: &str, retire: bool, reason: &str) -> Result<Value> {
        if retire {
            self.db().one("update topic set retired_at=current_timestamp,updated_at=current_timestamp,reason=? where workspace=? and id=? and retired_at is null returning *",&[reason,self.workspace,id])
        } else {
            self.db().one("update topic set retired_at=null,reason=null,updated_at=current_timestamp where workspace=? and id=? and retired_at is not null returning *",&[self.workspace,id])
        }
    }
    pub fn link(&self, id: &str, kind: &str, target: &str) -> Result<Value> {
        ensure!(
            matches!(kind, "related" | "blocked-by"),
            "expected related or blocked-by"
        );
        self.topic(id)?;
        self.topic(target)?;
        self.db().one(
            "insert into edge values(?,?,?,?) returning *",
            &[self.workspace, id, kind, target],
        )
    }
    pub fn findings(&self, id: &str) -> Result<PathBuf> {
        let mut path = self.store.root.join("workspaces").join(self.workspace);
        if !id.is_empty() {
            path = path.join("topics").join(self.topic(id)?["id"].to_string());
        }
        path = path.join("findings");
        fs::create_dir_all(&path)?;
        Ok(path)
    }
    fn scope(&self, id: &str, history: bool) -> Result<Value> {
        let items=self.db().query("select id,kind,value,annotation,created_at,retired_at from item where workspace=? and topic is nullif(?,'') and (retired_at is null or ?='yes') order by id",&[self.workspace,id,if history{"yes"}else{"no"}])?;
        let path = self.findings(id)?;
        let mut files = vec![];
        for f in fs::read_dir(&path)? {
            let f = f?;
            if f.file_type()?.is_file() {
                files.push(f.file_name().to_string_lossy().to_string())
            }
        }
        files.sort();
        Ok(json!({"items":items,"findings_dir":path,"files":files}))
    }
    pub fn context(&self, id: &str, history: bool) -> Result<Value> {
        let mut out = json!({"workspace":self.workspace,"shared":self.scope("",history)?});
        if !id.is_empty() {
            out["topic"] = self.topic(id)?;
            out["local"] = self.scope(id, history)?;
            out["pending"] = self.pending(id)?;
            if history {
                out["handovers"]=json!(self.db().query("select * from handover_history where workspace=? and topic=? order by revision desc",&[self.workspace,id])?);
            }
            out["connections"]=json!(self.db().query("select t.id,t.title,case when t.parent=?2 then 'child' else 'parent' end as kind from topic t where t.workspace=?1 and (t.parent=?2 or t.id=(select parent from topic where workspace=?1 and id=?2))
 union select t.id,t.title,case when e.source=?2 or e.kind='related' then e.kind else 'blocks' end from edge e join topic t on t.id=case when e.source=?2 then e.target else e.source end where e.workspace=?1 and (e.source=?2 or e.target=?2)",&[self.workspace,id])?);
        }
        Ok(out)
    }
    pub fn pending(&self, id: &str) -> Result<Value> {
        Ok(json!(self.db().query("select * from proposal where workspace=?1 and (?2='' or topic=?2) and status='pending' order by id",&[self.workspace,id])?))
    }
    fn validate(&self, id: &str, kind: &str, value: &str) -> Result<()> {
        ensure!(!value.trim().is_empty(), "empty value");
        if !id.is_empty() {
            self.topic(id)?;
        }
        match kind {
            "ref" | "note" | "account" | "repo" | "file" => (),
            "handover" if !id.is_empty() => (),
            "retire-item" => {
                self.db().one("select id from item where workspace=? and topic is nullif(?,'') and id=? and retired_at is null",&[self.workspace,id,value])?;
            }
            _ => bail!("unsupported change"),
        }
        Ok(())
    }
    fn add(&self, id: &str, kind: &str, value: &str, note: &str) -> Result<Value> {
        self.validate(id, kind, value)?;
        let w = self.workspace;
        if kind == "handover" {
            return self.write_handover(id, value);
        }
        let result = if kind == "retire-item" {
            self.db().one("update item set retired_at=current_timestamp where workspace=? and topic is nullif(?,'') and id=? and retired_at is null returning *",&[w,id,value])?
        } else {
            self.db().one("insert into item(workspace,topic,kind,value,annotation) values(?,nullif(?,''),?,?,?) returning *",&[w,id,kind,value,note])?
        };
        self.touch(id)?;
        Ok(result)
    }
    pub fn change(&self, id: &str, kind: &str, value: &str, note: &str) -> Result<Value> {
        self.store.transaction(|| self.add(id, kind, value, note))
    }
    pub fn propose(&self, id: &str, kind: &str, value: &str, note: &str) -> Result<Value> {
        self.validate(id, kind, value)?;
        self.db().one("insert into proposal(workspace,topic,kind,value,annotation,revision) select workspace,id,?,?,?,revision from topic where workspace=? and id=? returning *",&[kind,value,note,self.workspace,id])
    }
    pub fn review(&self, ids: &[String], approve: bool) -> Result<Value> {
        self.store.transaction(||{
 let mut results=vec![];
 for id in ids{
 let p=self.db().one("update proposal set status=?,reviewed_at=current_timestamp where workspace=? and id=? and status='pending' returning *",&[if approve{"approved"}else{"rejected"},self.workspace,id])?;
 if approve{
 let topic=p["topic"].to_string();
 if p["kind"]=="handover"{ensure!(self.topic(&topic)?["revision"]==p["revision"],"handover changed since proposal, review again and resubmit")}
 self.add(&topic,p["kind"].as_str().unwrap(),p["value"].as_str().unwrap(),p["annotation"].as_str().unwrap())?;
 }
 results.push(p);
 }Ok(json!(results))
 })
    }
}
