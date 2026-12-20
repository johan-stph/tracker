use crate::Session;
use anyhow::{Context, Result, ensure};
use serde_json::{Value, json};

impl Session<'_> {
    pub fn inbox(&self, archived: bool) -> Result<Value> {
        Ok(Value::Array(self.db().query(
            "select * from inbox where workspace=? and topic is null
             and (archived_at is not null) = (?='yes') order by id desc",
            &[self.workspace, if archived { "yes" } else { "no" }],
        )?))
    }

    /// Retried deliveries of the same reference must not undo a filing or archive.
    pub fn capture(&self, kind: &str, value: &str, annotation: &str) -> Result<Value> {
        ensure!(matches!(kind, "note" | "ref"), "expected note or ref");
        let value = value.trim();
        ensure!(!value.is_empty(), "empty value");
        self.store.transaction(|| {
            if kind == "ref" {
                let mut found = self.db().query(
                    "select * from inbox where workspace=? and kind='ref' and value=?",
                    &[self.workspace, value],
                )?;
                if let Some(entry) = found.pop() {
                    return Ok(json!({"created":false,"entry":entry}));
                }
            }
            let entry = self.db().one(
                "insert into inbox(id,workspace,kind,value,annotation) values(?,?,?,?,?) returning *",
                &[&crate::new_id(),self.workspace, kind, value, annotation],
            )?;
            Ok(json!({"created":true,"entry":entry}))
        })
    }

    pub fn archive_inbox(&self, id: &str, archive: bool) -> Result<Value> {
        self.db().one(
            "update inbox set archived_at=case when ?1='yes' then current_timestamp end
             where workspace=?2 and id=?3 and topic is null
             and (archived_at is null)=(?1='yes') returning *",
            &[if archive { "yes" } else { "no" }, self.workspace, id],
        )
    }

    /// Claim the entry and create its topic context in one transaction.
    pub fn file_inbox(&self, id: &str, destination: &str, create: bool) -> Result<Value> {
        self.store.transaction(|| {
            let entry = self.db().one(
                "select * from inbox where workspace=? and id=? and archived_at is null and topic is null",
                &[self.workspace, id],
            ).context("inbox entry unavailable")?;
            let topic = if create {
                self.insert_topic(destination, "")?
            } else {
                self.topic(destination)?
            };
            ensure!(topic["retired_at"].is_null(), "select an active topic");
            let topic_id = topic["id"].as_str().unwrap();
            let item = self.add(
                topic_id,
                entry["kind"].as_str().context("missing kind")?,
                entry["value"].as_str().context("missing value")?,
                entry["annotation"].as_str().context("missing annotation")?,
            )?;
            self.db().query("update inbox set topic=? where workspace=? and id=?",
                &[topic_id,self.workspace,id])?;
            Ok(json!({"topic":topic,"item":item}))
        })
    }
}
