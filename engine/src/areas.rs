use super::Session;
use anyhow::{Context, Result, ensure};
use serde_json::{Value, json};

impl Session<'_> {
    pub fn areas(&self) -> Result<Value> {
        Ok(json!(self.db().query(
            "select id,name from area where workspace=? order by name",
            &[self.workspace]
        )?))
    }

    pub fn save_area(&self, id: &str, name: &str) -> Result<Value> {
        let name = name.trim();
        ensure!(
            !name.is_empty()
                && !name.eq_ignore_ascii_case("Uncategorized")
                && !name.contains(['\n', '\r']),
            "Choose a nonempty area name other than Uncategorized"
        );
        let result = if id.is_empty() {
            self.db().one(
                "insert into area(workspace,name) values(?,?) returning *",
                &[self.workspace, name],
            )
        } else {
            self.db().one(
                "update area set name=? where workspace=? and id=? returning *",
                &[name, self.workspace, id],
            )
        };
        result.map_err(|e| {
            if e.to_string().contains("UNIQUE constraint") {
                anyhow::anyhow!("An area with this name already exists")
            } else {
                e
            }
        })
    }

    pub fn remove_area(&self, id: &str) -> Result<Value> {
        self.db().one(
            "delete from area where workspace=? and id=? returning *",
            &[self.workspace, id],
        )
    }

    pub fn create_in(&self, title: &str, parent: &str, area: &str) -> Result<Value> {
        self.store.transaction(|| {
            let topic = self.create(title, "")?;
            self.place(&topic["id"].to_string(), parent, area)
        })
    }

    pub fn move_topic(&self, id: &str, parent: &str, area: &str) -> Result<Value> {
        self.store.transaction(|| self.place(id, parent, area))
    }

    fn place(&self, id: &str, parent: &str, area: &str) -> Result<Value> {
        let w = self.workspace;
        self.topic(id)?;
        ensure!(
            parent.is_empty() || area.is_empty(),
            "Choose either a parent or an area"
        );
        if !parent.is_empty() {
            self.topic(parent)?;
            let cycle = self.db().query(
                "with recursive ancestors(id,parent) as (
                select id,parent from topic where workspace=? and id=?
                union select t.id,t.parent from topic t join ancestors a on t.id=a.parent
            ) select id from ancestors where id=cast(? as integer)",
                &[w, parent, id],
            )?;
            ensure!(
                cycle.is_empty(),
                "A topic cannot be moved under itself or its descendants"
            );
        }
        self.db().query(
            "delete from topic_area where workspace=? and topic=?",
            &[w, id],
        )?;
        if !area.is_empty() {
            self.db()
                .one("select id from area where workspace=? and id=?", &[w, area])
                .context("Unknown area in this workspace")?;
            self.db().query(
                "insert into topic_area(workspace,topic,area_id) values(?,?,?)",
                &[w, id, area],
            )?;
        }
        self.db().query("update topic set parent=nullif(?,''),updated_at=current_timestamp where workspace=? and id=?",&[parent,w,id])?;
        self.topic(id)
    }
}
