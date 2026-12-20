//! Line-delimited JSON-RPC over stdio. One workspace per process.
use anyhow::{Context, Result, bail};
use serde_json::{Value, json};
use std::{
    env,
    io::{self, BufRead, Write},
};
use tracker_engine::{Session, Store, home};
fn tools() -> Value {
    let mut out = vec![];
    for (name, description, required, optional) in [
        ("areas", "List areas for organizing this workspace", "", ""),
        ("create_area", "Create a named area", "name", ""),
        (
            "create_topic",
            "Create a topic under a parent or in an area",
            "title",
            "area parent",
        ),
        (
            "move_topic",
            "Move a branch to a parent or area, or set ungrouped to true",
            "id",
            "area parent ungrouped",
        ),
        ("topics", "List active topics in this workspace", "", ""),
        (
            "search",
            "Search active and retired topics in this workspace",
            "query",
            "",
        ),
        (
            "context",
            "Read shared defaults and topic handover, items and current revision",
            "id",
            "",
        ),
        (
            "track",
            "When requested, find or create a topic by reference",
            "pointer title",
            "",
        ),
        (
            "add",
            "Save topic context immediately. For retire-item pass the obsolete item ID as value.",
            "id kind value",
            "annotation",
        ),
        (
            "handover",
            "Save a handover immediately using the revision from context",
            "id revision value",
            "",
        ),
    ] {
        let mut props = json!({});
        for key in required
            .split_whitespace()
            .chain(optional.split_whitespace())
        {
            props[key] = match key {
                "revision" => json!({"type":"integer","minimum":0}),
                "ungrouped" => json!({"type":"boolean"}),
                "area" | "parent" | "id" => json!({"type":"integer","minimum":1}),
                "kind" => {
                    json!({"type":"string","enum":["ref","file","account","repo","note","retire-item"]})
                }
                _ => json!({"type":"string","minLength":1}),
            };
        }
        out.push(json!({"name":name,"description":description,"inputSchema":{"type":"object","properties":props,"additionalProperties":false,"required":required.split_whitespace().collect::<Vec<_>>()}}));
    }
    json!({"tools":out})
}
fn call(s: &Session, name: &str, a: &Value) -> Result<Value> {
    let text = |key: &str| {
        a[key]
            .as_str()
            .filter(|v| !v.trim().is_empty())
            .with_context(|| format!("expected non-empty {key}"))
    };
    let id = || {
        a["id"]
            .as_u64()
            .context("expected numeric id")
            .map(|v| v.to_string())
    };
    let location = |key: &str| -> Result<String> {
        match a.get(key) {
            None => Ok(String::new()),
            Some(v) => Ok(v
                .as_u64()
                .filter(|n| *n > 0)
                .context("expected positive location ID")?
                .to_string()),
        }
    };
    match name {
        "areas" => s.areas(),
        "create_area" => s.save_area("", text("name")?),
        "create_topic" => s.create_in(text("title")?, &location("parent")?, &location("area")?),
        "move_topic" => {
            let (parent, area) = (location("parent")?, location("area")?);
            if (area.is_empty() && parent.is_empty()) != (a["ungrouped"] == true) {
                bail!("Choose an area, parent or ungrouped")
            }
            s.move_topic(&id()?, &parent, &area)
        }
        "topics" => s.list(false),
        "search" => s.search(text("query")?, false),
        "context" => s.context(&id()?, false),
        "track" => s.track(text("pointer")?, text("title")?),
        "handover" => s.edit_handover(
            &id()?,
            &a["revision"]
                .as_u64()
                .context("expected revision")?
                .to_string(),
            text("value")?,
        ),
        "add" if text("kind")? != "handover" => s.change(
            &id()?,
            text("kind")?,
            text("value")?,
            a["annotation"].as_str().unwrap_or(""),
        ),
        _ => bail!("unknown tool"),
    }
}
fn error(id: &Value, code: i32, message: &str) -> Value {
    json!({"jsonrpc":"2.0","id":id,"error":{"code":code,"message":message}})
}
fn reply(s: &Session, r: Value) -> Option<Value> {
    let id = &r["id"];
    if r["jsonrpc"] != "2.0" || !r["method"].is_string() {
        return Some(error(id, -32600, "Invalid request"));
    }
    r.get("id")?;
    let p = &r["params"];
    let result = match r["method"].as_str()? {
        "initialize" => {
            let version = p["protocolVersion"]
                .as_str()
                .filter(|v| matches!(*v, "2025-03-26" | "2025-06-18"))
                .unwrap_or("2025-11-25");
            json!({"protocolVersion":version,"capabilities":{"tools":{}},"serverInfo":{"name":"tracker","version":env!("CARGO_PKG_VERSION")}})
        }
        "ping" => json!({}),
        "tools/list" => tools(),
        "tools/call" => {
            let Some(name) = p["name"].as_str() else {
                return Some(error(id, -32602, "Missing tool name"));
            };
            if !tools()["tools"]
                .as_array()
                .unwrap()
                .iter()
                .any(|t| t["name"] == name)
            {
                return Some(error(id, -32602, "Unknown tool"));
            }
            let (failed, msg) = match call(s, name, &p["arguments"]) {
                Ok(v) => (false, v.to_string()),
                Err(e) => (true, e.to_string()),
            };
            json!({"content":[{"type":"text","text":msg}],"isError":failed})
        }
        _ => return Some(error(id, -32601, "Method not found")),
    };
    Some(json!({"jsonrpc":"2.0","id":id,"result":result}))
}
fn main() -> Result<()> {
    let store = Store::open(home()?)?;
    let workspace = env::var("TRACKER_WORKSPACE").unwrap_or("other".into());
    let s = store.session(&workspace)?;
    let mut stdout = io::stdout().lock();
    for line in io::stdin().lock().lines() {
        let response = match serde_json::from_str(&line?) {
            Ok(r) => reply(&s, r),
            Err(_) => Some(error(&Value::Null, -32700, "Parse error")),
        };
        if let Some(r) = response {
            writeln!(stdout, "{r}")?;
            stdout.flush()?;
        }
    }
    Ok(())
}
