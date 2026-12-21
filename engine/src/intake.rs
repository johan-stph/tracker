//! Desktop intake is global until review. Only accepted summaries enter topic context.
use crate::{Session, Store, new_id};
use anyhow::{Context, Result, ensure};
use serde_json::{Value, json};

impl Store {
    pub fn accept_new_workspace(
        &self,
        name: &str,
        id: &str,
        title: &str,
        summary: &str,
    ) -> Result<Value> {
        self.transaction(|| {
            self.create_workspace(name)?;
            self.session(name)?.file_review(id, "", title, "", summary)
        })
    }

    pub fn intake(&self) -> Result<Value> {
        Ok(json!({
            "messages": self.db.query("select * from intake order by id desc",&[])?,
            "people": self.db.query("select * from person order by name collate nocase",&[])?,
            "links": self.db.query("select person,workspace,ifnull(area,'') area,ifnull(topic,'') topic,role from affiliation",&[])?,
            "areas": self.db.query("select workspace,id,path from area_tree order by path",&[])?,
            "topics": self.db.query("select workspace,id,title,area_id,area from located_topic where retired_at is null order by title",&[])?
        }))
    }

    pub fn receive(&self, original: &str, subject: &str, scopes: &str) -> Result<Value> {
        ensure!(!original.trim().is_empty(), "Empty capture");
        for w in serde_json::from_str::<Vec<String>>(scopes)? {
            self.session(&w)?;
        }
        self.db.one(
            "insert into intake(id,original,subject,scopes) values(?,?,?,?) returning id",
            &[&new_id(), original, subject, scopes],
        )
    }

    pub fn suggest(&self, id: &str, suggestion: &str, failure: &str) -> Result<Value> {
        self.db.one(
            "update intake set suggestion=?,failure=? where id=? and topic is null returning id",
            &[suggestion, failure, id],
        )
    }

    pub fn dismiss(&self, id: &str, restore: bool) -> Result<Value> {
        self.db.one(
            "update intake set archived_at=case when ?='archive' then current_timestamp end
            where id=? and topic is null returning id",
            &[if restore { "restore" } else { "archive" }, id],
        )
    }

    pub fn save_person(&self, raw: &str) -> Result<Value> {
        let input: Value = serde_json::from_str(raw)?;
        let field = |k: &str| input[k].as_str().context("missing contact field");
        let id = field("id")?;
        ensure!(!field("name")?.trim().is_empty(), "Enter a name");
        self.transaction(||{
            let result=self.db.one("insert into person(id,name,emails,language,greeting,notes) values(?,?,?,?,?,?)
                on conflict(id) do update set name=excluded.name,emails=excluded.emails,language=excluded.language,
                greeting=excluded.greeting,notes=excluded.notes returning id",
                &[id,field("name")?,field("emails")?,field("language")?,field("greeting")?,field("notes")?])?;
            self.db.query("delete from affiliation where person=?",&[id])?;
            for link in input["links"].as_array().context("missing relationships")? {
                let get=|k:&str|link[k].as_str().context("missing relationship field");
                self.db.query("insert into affiliation(person,workspace,area,topic,role) values(?,?,nullif(?,''),nullif(?,''),?)",
                    &[id,get("workspace")?,get("area")?,get("topic")?,get("role")?])
                    .context("Check for duplicate or unavailable relationships")?;
            }
            Ok(result)
        })
    }
}

impl Session<'_> {
    pub(super) fn people(&self, id: &str) -> Result<Value> {
        Ok(json!(self.db().query(
            "with recursive parents(id) as (
            select area_id from topic where workspace=?1 and id=?2
            union select parent from area join parents on area.id=parents.id)
            select p.*,l.role,l.topic,a.path area from affiliation l join person p on p.id=l.person
            left join area_tree a on a.id=l.area where l.workspace=?1 and
            ((l.topic is null and l.area is null) or l.topic=?2 or l.area in parents)
            order by l.topic is not null desc,a.depth desc,p.name",
            &[self.workspace, id]
        )?))
    }

    pub fn routing(&self) -> Result<Value> {
        let w = self.workspace;
        Ok(json!({"workspace":w,
            "areas":self.db().query("select id,path from area_tree where workspace=?",&[w])?,
            "topics":self.db().query("select id,title,area_id from topic where workspace=? and retired_at is null",&[w])?,
            "references":self.db().query("select topic,value,annotation from item where workspace=? and kind in ('ref','repo') and retired_at is null",&[w])?,
            "people":self.db().query("select p.name,p.emails,l.role,l.area,l.topic from person p join affiliation l on p.id=l.person where l.workspace=?",&[w])?
        }))
    }

    pub fn accept(
        &self,
        id: &str,
        target: &str,
        title: &str,
        area: &str,
        summary: &str,
    ) -> Result<Value> {
        self.store
            .transaction(|| self.file_review(id, target, title, area, summary))
    }

    fn file_review(
        &self,
        id: &str,
        target: &str,
        title: &str,
        area: &str,
        summary: &str,
    ) -> Result<Value> {
        let topic = if target.is_empty() {
            self.insert_topic(title, area)?
        } else {
            self.topic(target)?
        };
        ensure!(topic["retired_at"].is_null(), "Select an active topic");
        let tid = topic["id"].as_str().context("missing topic")?;
        self.db()
            .one(
                "update intake set workspace=?,topic=?,archived_at=current_timestamp
                where id=? and topic is null and archived_at is null returning id",
                &[self.workspace, tid, id],
            )
            .context("Capture already handled")?;
        self.add(tid, "note", summary, "Inbox")?;
        Ok(json!({"topic":topic}))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn scoped_people_and_review() -> Result<()> {
        let root = std::env::temp_dir().join(new_id());
        let store = Store::open(root.clone())?;
        store.create_workspace("work")?;
        let work = store.session("work")?;
        let other = store.session("other")?;
        let parent = work.save_area("", "Parent", None)?;
        let area = parent["id"].as_str().unwrap();
        let child = work.save_area("", "Child", Some(area))?;
        let topic = work.create("Project", child["id"].as_str().unwrap())?;
        let id = topic["id"].as_str().unwrap();
        let unrelated = work.create("Elsewhere", "")?;
        let mut person = json!({"id":new_id(),"name":"Alex","emails":"alex@example.org",
            "language":"German","greeting":"Hallo Alex","notes":"", "links":[
            {"workspace":"work","area":area,"topic":"","role":"Owner"},
            {"workspace":"work","area":"","topic":id,"role":"Reviewer"}
        ]});
        store.save_person(&person.to_string())?;
        assert_eq!(work.context(id, false)?["people"][0]["role"], "Reviewer");
        assert_eq!(
            work.context(id, false)?["people"][1]["greeting"],
            "Hallo Alex"
        );
        assert_eq!(work.people(unrelated["id"].as_str().unwrap())?, json!([]));
        assert_eq!(other.routing()?["people"], json!([]));
        person["links"][0]["workspace"] = json!("other");
        assert!(store.save_person(&person.to_string()).is_err());
        assert_eq!(work.people(id)?.as_array().unwrap().len(), 2);
        let message = store.receive("Original thread", "Subject", r#"["work"]"#)?;
        let key = message["id"].as_str().unwrap();
        assert!(other.accept(key, id, "", "", "Wrong workspace").is_err());
        work.accept(key, id, "", "", "Reply by Friday")?;
        assert!(work.accept(key, id, "", "", "Duplicate").is_err());
        let context = work.context(id, false)?;
        assert!(!context.to_string().contains("Original thread"));
        assert_eq!(context["local"]["items"][0]["value"], "Reply by Friday");
        assert!(
            store
                .accept_new_workspace("unused", key, "Duplicate", "No")
                .is_err()
        );
        assert!(store.session("unused").is_err());
        drop(store);
        assert_eq!(
            Store::open(root.clone())?.intake()?["messages"][0]["original"],
            "Original thread"
        );
        std::fs::remove_dir_all(root)?;
        Ok(())
    }
}
