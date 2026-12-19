use serde_json::{Value, json};
use std::{
    io::Write,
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
    for line in [
        json!({"method":"initialize","params":{"protocolVersion":"2025-06-18"},"id":1}),
        json!({"method":"notifications/initialized"}),
        json!({"method":"tools/list","id":2}),
        json!({"method":"tools/call","params":{"name":"track","arguments":{"pointer":"T-1","title":"First"}},"id":3}),
        json!({"method":"tools/call","params":{"name":"propose","arguments":{"id":1,"kind":"note","value":"hello"}},"id":4}),
        json!({"method":"tools/call","params":{"name":"context","arguments":{"id":1}},"id":5}),
        json!({"method":"tools/call","params":{"name":"approve"},"id":6}),
    ] {
        let mut line = line;
        line["jsonrpc"] = json!("2.0");
        writeln!(stdin, "{line}").unwrap();
    }
    drop(stdin);
    let output = child.wait_with_output().unwrap();
    assert!(output.status.success());
    let lines: Vec<Value> = String::from_utf8(output.stdout)
        .unwrap()
        .lines()
        .map(|l| serde_json::from_str(l).unwrap())
        .collect();
    assert_eq!(lines.len(), 6);
    assert_eq!(lines[0]["result"]["protocolVersion"], "2025-06-18");
    assert_eq!(lines[1]["result"]["tools"].as_array().unwrap().len(), 5);
    let context: Value =
        serde_json::from_str(lines[4]["result"]["content"][0]["text"].as_str().unwrap()).unwrap();
    assert_eq!(context["pending"][0]["value"], "hello");
    assert_eq!(lines[5]["error"]["code"], -32602);
    fs_cleanup(dir)
}
fn fs_cleanup(dir: std::path::PathBuf) {
    std::fs::remove_dir_all(dir).unwrap();
}
