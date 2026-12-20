use serde_json::{Value, json};
use std::{
    io::{BufRead, BufReader, Write},
    process::{Command, Stdio},
};
#[test]
fn session() {
    let dir = std::env::temp_dir().join(format!("tracker-mcp-{}", std::process::id()));
    let mut child = Command::new(env!("CARGO_BIN_EXE_tracker-mcp"))
        .env("TRACKER_HOME", &dir)
        .env("TRACKER_WORKSPACE", "other")
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .spawn()
        .unwrap();
    let mut stdin = child.stdin.take().unwrap();
    let mut output = BufReader::new(child.stdout.take().unwrap());
    let mut lines = Vec::new();
    let mut topic = Value::Null;
    let mut area = Value::Null;
    for line in [
        json!({"method":"initialize","params":{"protocolVersion":"2025-06-18"},"id":1}),
        json!({"method":"notifications/initialized"}),
        json!({"method":"tools/list","id":2}),
        json!({"method":"tools/call","params":{"name":"track","arguments":{"pointer":"T-1","title":"First"}},"id":3}),
        json!({"method":"tools/call","params":{"name":"add","arguments":{"id":"topic","kind":"note","value":"hello"}},"id":4}),
        json!({"method":"tools/call","params":{"name":"handover","arguments":{"id":"topic","revision":0,"value":"saved"}},"id":7}),
        json!({"method":"tools/call","params":{"name":"handover","arguments":{"id":"topic","revision":0,"value":"stale"}},"id":8}),
        json!({"method":"tools/call","params":{"name":"context","arguments":{"id":"topic"}},"id":5}),
        json!({"method":"tools/call","params":{"name":"approve"},"id":6}),
        json!({"method":"tools/call","params":{"name":"create_area","arguments":{"name":"UI"}},"id":9}),
        json!({"method":"tools/call","params":{"name":"move_topic","arguments":{"id":"topic","area":"area"}},"id":10}),
        json!({"method":"tools/call","params":{"name":"create_topic","arguments":{"title":"Appearance","area":"area"}},"id":11}),
    ] {
        let mut line = line;
        line["jsonrpc"] = json!("2.0");
        if line["params"]["arguments"]["id"] == "topic" {
            line["params"]["arguments"]["id"] = topic.clone();
        }
        if line["params"]["arguments"]["area"] == "area" {
            line["params"]["arguments"]["area"] = area.clone();
        }
        writeln!(stdin, "{line}").unwrap();
        if line.get("id").is_none() {
            continue;
        }
        let mut buf = String::new();
        output.read_line(&mut buf).unwrap();
        let response: Value = serde_json::from_str(&buf).unwrap();
        if matches!(line["id"].as_u64(), Some(3 | 9)) {
            let data: Value =
                serde_json::from_str(response["result"]["content"][0]["text"].as_str().unwrap())
                    .unwrap();
            if line["id"] == 3 {
                topic = data["matches"][0]["id"].clone()
            } else {
                area = data["id"].clone()
            }
        }
        lines.push(response);
    }
    drop(stdin);
    let output = child.wait_with_output().unwrap();
    assert!(output.status.success());
    assert_eq!(lines.len(), 11);
    assert_eq!(lines[0]["result"]["protocolVersion"], "2025-06-18");
    assert_eq!(lines[1]["result"]["tools"].as_array().unwrap().len(), 10);
    let context: Value =
        serde_json::from_str(lines[6]["result"]["content"][0]["text"].as_str().unwrap()).unwrap();
    assert_eq!(context["local"]["items"][1]["value"], "hello");
    assert_eq!(context["topic"]["handover"], "saved");
    assert_eq!(context["pending"], json!([]));
    assert_eq!(lines[7]["error"]["code"], -32602);
    let child: Value =
        serde_json::from_str(lines[10]["result"]["content"][0]["text"].as_str().unwrap()).unwrap();
    assert_eq!(child["area"], "UI");
    assert_eq!(child["area_id"], area);
    fs_cleanup(dir)
}
fn fs_cleanup(dir: std::path::PathBuf) {
    std::fs::remove_dir_all(dir).unwrap();
}
