use super::{Session, new_id};
use anyhow::{Context, Result, ensure};
use serde_json::{Value, json};

impl Session<'_> {
    pub fn areas(&self) -> Result<Value> {
        Ok(json!(self.db().query("select id,name,parent,path,depth from area_tree where workspace=? order by path collate nocase",&[self.workspace])?))
    }
    pub fn save_area(&self, id: &str, name: &str, parent: Option<&str>) -> Result<Value> {
        let name = name.trim();
        ensure!(
            !name.is_empty()
                && !name.eq_ignore_ascii_case("Uncategorized")
                && !name.contains(['\n', '\r']),
            "Choose a nonempty area name other than Uncategorized"
        );
        self.store
            .transaction(|| {
                let w = self.workspace;
                if id.is_empty() {
                    self.db().one(
                        "insert into area values(?,?,?,nullif(?,'')) returning *",
                        &[&new_id(), w, name, parent.unwrap_or("")],
                    )
                } else {
                    if let Some(p) = parent {
                        return self.reparent(id, p, Some(name));
                    }
                    self.db().one(
                        "update area set name=? where workspace=? and id=? returning *",
                        &[name, w, id],
                    )
                }
            })
            .map_err(|e| {
                if e.to_string().contains("UNIQUE constraint") {
                    anyhow::anyhow!("An area with this name already exists here")
                } else {
                    e
                }
            })
    }
    pub fn move_area(&self, id: &str, parent: &str) -> Result<Value> {
        self.store.transaction(|| self.reparent(id, parent, None))
    }
    fn reparent(&self, id: &str, parent: &str, name: Option<&str>) -> Result<Value> {
        let w = self.workspace;
        if !parent.is_empty() {
            let row = self
                .db()
                .one(
                    "with recursive ancestors(id,parent) as (
                select id,parent from area where workspace=? and id=?
                union all select a.id,a.parent from area a join ancestors p on a.id=p.parent
            ) select max(id=?) as cycle from ancestors having count(*)>0",
                    &[w, parent, id],
                )
                .context("Unknown parent area")?;
            ensure!(
                row["cycle"] == 0,
                "Cannot move an area inside itself or a descendant"
            );
        }
        self.db().one(
            "update area set parent=nullif(?,''),name=coalesce(nullif(?,''),name) where workspace=? and id=? returning *",
            &[parent,name.unwrap_or(""), w, id],
        )
    }
    pub fn remove_area(&self, id: &str) -> Result<Value> {
        self.store.transaction(|| {
            let w = self.workspace;
            ensure!(
                self.db()
                    .query(
                        "select id from area where workspace=? and parent=? limit 1",
                        &[w, id]
                    )?
                    .is_empty(),
                "Move or remove subareas first"
            );
            self.db().query(
                "update topic set area_id=null where workspace=? and area_id=?",
                &[w, id],
            )?;
            self.db().one(
                "delete from area where workspace=? and id=? returning *",
                &[w, id],
            )
        })
    }
    pub fn create(&self, title: &str, area: &str) -> Result<Value> {
        self.store.transaction(|| self.insert_topic(title, area))
    }
    pub(super) fn insert_topic(&self, title: &str, area: &str) -> Result<Value> {
        ensure!(!title.trim().is_empty(), "empty title");
        let id = new_id();
        self.db().query(
            "insert into topic(id,workspace,title,area_id) values(?,?,?,nullif(?,''))",
            &[&id, self.workspace, title, area],
        )?;
        self.topic(&id)
    }
    pub fn move_topic(&self, id: &str, area: &str) -> Result<Value> {
        self.store.transaction(||{
            self.db().query("update topic set area_id=nullif(?,''),updated_at=current_timestamp where workspace=? and id=?",&[area,self.workspace,id])?;
            self.topic(id)
        })
    }
}
