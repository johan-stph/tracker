use super::Session;
use anyhow::{Result, ensure};
use serde_json::{Value, json};

impl Session<'_> {
    pub fn conversations(&self, topic: &str) -> Result<Value> {
        Ok(json!(self.db().query(
            "select * from conversation where workspace=?1 and (?2='' or topic=?2)
             order by last_used desc,id desc",
            &[self.workspace, topic]
        )?))
    }

    pub fn remember(
        &self,
        topic: &str,
        assistant: &str,
        directory: &str,
        session: &str,
    ) -> Result<Value> {
        ensure!(
            session.len() == 36
                && session.bytes().enumerate().all(|(i, b)| {
                    if matches!(i, 8 | 13 | 18 | 23) {
                        b == b'-'
                    } else {
                        b.is_ascii_hexdigit()
                    }
                }),
            "invalid session UUID"
        );
        ensure!(
            std::path::Path::new(directory).is_absolute(),
            "expected absolute directory"
        );
        self.db().one(
            "insert into conversation(id,workspace,topic,assistant,directory,session_id)
             values(?,?,?,?,?,lower(?))
             on conflict(assistant,session_id) do update set last_used=current_timestamp
             where conversation.workspace=excluded.workspace and conversation.topic=excluded.topic
               and conversation.directory=excluded.directory returning *",
            &[
                &crate::new_id(),
                self.workspace,
                topic,
                assistant,
                directory,
                session,
            ],
        )
    }

    pub fn conversation(&self, topic: &str, id: &str) -> Result<Value> {
        self.db().one(
            "select * from conversation where workspace=? and topic=? and id=?",
            &[self.workspace, topic, id],
        )
    }
}
