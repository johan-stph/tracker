INSERT INTO topic
 SELECT t.uuid,t.workspace,t.title,coalesce(t.folder,p.folder,a.uuid),t.handover,t.revision,
 t.created_at,t.updated_at,coalesce(t.retired_at,case when t.folder is not null then current_timestamp end),
 case when t.folder is not null and t.retired_at is null then 'Converted to area' else t.reason end
 FROM old_topic t LEFT JOIN old_topic p ON p.id=t.parent
 LEFT JOIN old_topic_area ta ON ta.topic=t.id LEFT JOIN old_area a ON a.id=ta.area_id;
INSERT INTO legacy_topic SELECT uuid,id FROM old_topic;
INSERT INTO item SELECT i.uuid,i.workspace,t.uuid,i.kind,i.value,i.annotation,i.created_at,i.retired_at
 FROM old_item i LEFT JOIN old_topic t ON t.id=i.topic;
INSERT INTO proposal SELECT p.uuid,p.workspace,t.uuid,p.kind,
 CASE WHEN p.kind='retire-item' THEN coalesce(i.uuid,p.value) ELSE p.value END,
 p.annotation,p.revision,p.status,p.created_at,p.reviewed_at
 FROM old_proposal p JOIN old_topic t ON t.id=p.topic LEFT JOIN old_item i ON i.id=p.value;
INSERT INTO edge SELECT e.workspace,s.uuid,e.kind,t.uuid FROM old_edge e
 JOIN old_topic s ON s.id=e.source JOIN old_topic t ON t.id=e.target;
INSERT INTO handover_history SELECT h.workspace,t.uuid,h.revision,h.handover,h.replaced_at
 FROM old_handover_history h JOIN old_topic t ON t.id=h.topic;
INSERT INTO inbox SELECT i.uuid,i.workspace,i.kind,i.value,i.annotation,i.created_at,i.archived_at,t.uuid
 FROM old_inbox i LEFT JOIN old_topic t ON t.id=i.topic;
INSERT INTO conversation SELECT c.uuid,c.workspace,t.uuid,c.assistant,c.directory,c.session_id,c.last_used
 FROM old_conversation c JOIN old_topic t ON t.id=c.topic;
DROP TABLE old_topic_area;
DROP TABLE old_area;
DROP TABLE old_item;
DROP TABLE old_proposal;
DROP TABLE old_edge;
DROP TABLE old_handover_history;
DROP TABLE old_inbox;
DROP TABLE old_conversation;
DROP TABLE old_topic;
