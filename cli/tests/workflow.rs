use serde_json::Value;
use std::{
    fs,
    path::PathBuf,
    process::{Command, Output},
};
struct Sandbox(PathBuf);
impl Sandbox {
    fn new(name: &str) -> Self {
        Self(std::env::temp_dir().join(format!("tracker-test-{}-{name}", std::process::id())))
    }
    fn run(&self, args: &[&str]) -> Output {
        Command::new(env!("CARGO_BIN_EXE_tracker"))
            .env("TRACKER_HOME", &self.0)
            .env("TRACKER_WORKSPACE", "other")
            .arg("--json")
            .args(args)
            .output()
            .unwrap()
    }
    fn ok(&self, args: &[&str]) -> Value {
        let o = self.run(args);
        assert!(
            o.status.success(),
            "{args:?} {}",
            String::from_utf8_lossy(&o.stderr)
        );
        serde_json::from_slice(&o.stdout).unwrap()
    }
    fn fail(&self, args: &[&str]) {
        assert!(!self.run(args).status.success(), "{args:?}")
    }
}
impl Drop for Sandbox {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}
#[test]
fn scope() {
    let t = Sandbox::new("scope");
    t.ok(&["workspace", "create", "work"]);
    t.ok(&["-w", "work", "workspace", "add", "account", "alice"]);
    t.ok(&[
        "-w",
        "work",
        "track",
        "https://example.com/browse/T-12?x=y",
        "hidden",
    ]);
    t.ok(&["-w", "work", "propose", "1", "note", "private"]);
    t.fail(&["context", "1"]);
    t.fail(&["approve", "1"]);
    t.fail(&["create", "no", "--parent", "1"]);
    assert_eq!(t.ok(&["search", "T-12"]).as_array().unwrap().len(), 0);
    assert_eq!(
        t.ok(&["search", "T-12", "--all-workspaces"])[0]["workspace"],
        "work"
    );
    assert_eq!(t.ok(&["track", "T-12"])["created"], true);
    t.fail(&["link", "2", "related", "1"]);
    assert!(!t.ok(&["show", "2"]).to_string().contains("alice"));
    t.ok(&["-w", "work", "retire", "1", "merged"]);
    let found = t.ok(&["-w", "work", "track", "T-12"]);
    assert_eq!(found["created"], false);
    assert!(found["matches"][0]["retired_at"].is_string());
    t.ok(&["-w", "work", "restore", "1"]);
}
#[test]
fn review() {
    let t = Sandbox::new("review");
    t.ok(&["create", "parent"]);
    t.ok(&["create", "child", "--parent", "1"]);
    t.ok(&["create", "other"]);
    t.ok(&["link", "2", "blocked-by", "3"]);
    t.ok(&["propose", "2", "note", "don't forget 🦀"]);
    t.ok(&["propose", "2", "handover", "old"]);
    t.ok(&["add", "2", "handover", "current"]);
    t.fail(&["approve", "1", "2"]);
    assert_eq!(t.ok(&["pending"]).as_array().unwrap().len(), 2);
    t.ok(&["approve", "1"]);
    t.ok(&["reject", "2"]);
    let c = t.ok(&["context", "2"]);
    assert_eq!(c["connections"].as_array().unwrap().len(), 2);
    assert_eq!(c["topic"]["handover"], "current");
    assert_eq!(c["local"]["items"][0]["value"], "don't forget 🦀");
    t.ok(&["propose", "2", "retire-item", "1"]);
    t.ok(&["approve", "3"]);
    assert_eq!(
        t.ok(&["show", "2"])["local"]["items"]
            .as_array()
            .unwrap()
            .len(),
        0
    );
    assert!(t.ok(&["show", "2", "--history"])["local"]["items"][0]["retired_at"].is_string());
}
#[test]
fn concurrent_ticket() {
    let t = Sandbox::new("race");
    std::thread::scope(|s| {
        let workers: Vec<_> = (0..8)
            .map(|_| s.spawn(|| t.ok(&["track", "T-42"])))
            .collect();
        for w in workers {
            assert_eq!(w.join().unwrap()["matches"][0]["id"], 1)
        }
    });
    assert_eq!(t.ok(&["list"]).as_array().unwrap().len(), 1);
}
#[test]
fn backup() {
    let t = Sandbox::new("backup");
    let b = Sandbox::new("restore");
    t.ok(&["create", "fresh"]);
    let dir = t.ok(&["findings", "1"]);
    fs::write(
        PathBuf::from(dir.as_str().unwrap()).join("why.md"),
        "details",
    )
    .unwrap();
    t.ok(&["backup", b.0.to_str().unwrap()]);
    let c = b.ok(&["show", "1"]);
    assert_eq!(c["local"]["files"][0], "why.md");
    assert_eq!(c["topic"]["title"], "fresh");
    assert!(
        b.ok(&["start", "1", "explain", "--dry-run"])["prompt"]
            .as_str()
            .unwrap()
            .contains("context 1")
    );
}

#[test]
fn skill_install_is_independent_and_preserves_edits() {
    let t = Sandbox::new("skill");
    for custom in [false, true] {
        let run = || {
            let mut cmd = Command::new(env!("CARGO_BIN_EXE_tracker"));
            cmd.env("HOME", &t.0)
                .env_remove("CODEX_HOME")
                .env("TRACKER_HOME", t.0.join("unused"));
            if custom {
                cmd.env("CODEX_HOME", t.0.join("custom"));
            }
            cmd.args(["skill", "install", "--json"]).output().unwrap()
        };
        let file =
            t.0.join(if custom { "custom" } else { ".codex" })
                .join("skills/tracker/SKILL.md");
        for expected in ["installed", "unchanged"] {
            let out = run();
            assert!(out.status.success());
            let data: Value = serde_json::from_slice(&out.stdout).unwrap();
            assert_eq!(data["status"], expected);
            assert_eq!(data["path"], file.to_str().unwrap());
            assert_eq!(
                fs::read_to_string(&file).unwrap(),
                include_str!("../../skills/tracker/SKILL.md")
            );
        }
        fs::write(&file, "local edits").unwrap();
        assert!(!run().status.success());
        assert_eq!(fs::read_to_string(file).unwrap(), "local edits");
        assert!(!t.0.join("unused").exists());
    }
}

#[test]
fn inbox_delivery_and_filing() {
    let t = Sandbox::new("inbox");
    let email = [
        "inbox",
        "add",
        "ref",
        "https://mail.example/message/42",
        "Pilot roster",
    ];
    assert_eq!(t.ok(&email)["created"], true);
    assert_eq!(t.ok(&email)["created"], false);
    assert_eq!(t.ok(&["list"]), serde_json::json!([]));
    t.ok(&["create", "Pilot"]);
    assert!(!t.ok(&["context", "1"]).to_string().contains("Pilot roster"));
    t.ok(&["workspace", "create", "work"]);
    assert_eq!(t.ok(&["-w", "work", "inbox"]), serde_json::json!([]));
    t.fail(&["-w", "work", "inbox", "promote", "1", "Private"]);
    t.ok(&["-w", "work", "create", "Different workspace"]);
    t.fail(&["inbox", "file", "1", "2"]);
    t.ok(&["retire", "1"]);
    t.fail(&["inbox", "file", "1", "1"]);
    assert_eq!(t.ok(&["inbox"])[0]["annotation"], "Pilot roster");
    t.ok(&["restore", "1"]);
    assert_eq!(t.ok(&["inbox", "file", "1", "1"])["item"]["kind"], "ref");
    assert_eq!(
        t.ok(&["context", "1"])["local"]["items"][0]["annotation"],
        "Pilot roster"
    );
    t.fail(&["inbox", "promote", "1", "Duplicate"]);
    assert_eq!(t.ok(&email)["entry"]["topic"], 1);
    assert_eq!(t.ok(&["inbox"]), serde_json::json!([]));
}

#[test]
fn inbox_archive_and_promote() {
    let t = Sandbox::new("inbox-archive");
    t.fail(&["inbox", "add", "handover", "no"]);
    t.fail(&["inbox", "add", "note", " "]);
    t.ok(&["inbox", "add", "note", "Follow up"]);
    t.ok(&["inbox", "archive", "1"]);
    assert_eq!(t.ok(&["inbox"]), serde_json::json!([]));
    assert_eq!(
        t.ok(&["inbox", "list", "--archived"])[0]["value"],
        "Follow up"
    );
    t.fail(&["inbox", "promote", "1", "Test"]);
    t.ok(&["inbox", "restore", "1"]);
    t.fail(&["inbox", "promote", "1", " "]);
    let result = t.ok(&["inbox", "promote", "1", "Test"]);
    assert_eq!(result["topic"]["id"], 1);
    assert_eq!(result["item"]["value"], "Follow up");
    let start = t.ok(&["start", "1", "Check approvals", "--dry-run"]);
    let prompt = start["prompt"].as_str().unwrap();
    assert!(prompt.contains("primary topic 1"));
    assert!(prompt.contains("User objective: Check approvals"));
    assert_eq!(t.ok(&["inbox"]), serde_json::json!([]));
}

#[test]
fn desktop_snapshot() {
    let t = Sandbox::new("desktop");
    t.ok(&["workspace", "create", "work"]);
    t.ok(&["-w", "work", "create", "Private"]);
    t.ok(&["-w", "work", "inbox", "add", "note", "Private"]);
    t.ok(&["create", "Before"]);
    t.fail(&["rename", "1", "Cross workspace"]);
    t.fail(&["rename", "2", " "]);
    t.ok(&["rename", "2", "After"]);
    t.ok(&["handover", "2", "0", "Saved"]);
    t.fail(&["handover", "2", "0", "Stale"]);
    t.ok(&["add", "2", "note", "--json"]);
    t.ok(&["propose", "2", "note", "Review"]);
    let snapshot = t.ok(&["snapshot"]);
    assert!(!snapshot.to_string().contains("Private"));
    assert_eq!(snapshot["topics"][0]["title"], "After");
    assert_eq!(snapshot["topics"][0]["handover"], "Saved");
    assert_eq!(snapshot["items"][0]["value"], "--json");
    assert_eq!(snapshot["pending"][0]["value"], "Review");
}

#[test]
fn direct_save_history_and_scope() {
    let t = Sandbox::new("direct");
    t.ok(&["create", "Topic"]);
    t.ok(&["create", "Other"]);
    t.ok(&["workspace", "create", "work"]);
    t.ok(&["workspace", "add", "repo", "old"]);
    t.ok(&["workspace", "edit-item", "1", "new", "default"]);
    t.ok(&["workspace", "retire-item", "1"]);
    t.fail(&["-w", "work", "workspace", "restore-item", "1"]);
    t.fail(&["restore-item", "1", "1"]);
    assert_eq!(
        t.ok(&["workspace", "show", "--history"])["shared"]["items"][0]["value"],
        "new"
    );
    t.ok(&["workspace", "restore-item", "1"]);
    t.ok(&["add", "1", "note", "original"]);
    t.fail(&["edit-item", "2", "2", "wrong"]);
    t.fail(&["edit-item", "1", "2", " "]);
    t.ok(&["edit-item", "1", "2", "fixed", "caption"]);
    t.ok(&["retire-item", "1", "2"]);
    t.fail(&["edit-item", "1", "2", "hidden"]);
    t.fail(&["restore-item", "2", "2"]);
    assert_eq!(
        t.ok(&["context", "1"])["local"]["items"],
        serde_json::json!([])
    );
    let restored = t.ok(&["restore-item", "1", "2"]);
    assert_eq!(restored["annotation"], "caption");
    assert_eq!(restored["value"], "fixed");
    t.fail(&["restore-item", "1", "2"]);
    t.ok(&["handover", "1", "0", "first"]);
    t.ok(&["add", "1", "handover", "next"]);
    t.fail(&["handover", "1", "1", "stale"]);
    t.ok(&["handover", "1", "2", ""]);
    let history = t.ok(&["context", "1", "--history"]);
    assert_eq!(history["topic"]["handover"], "");
    assert_eq!(history["handovers"][0]["handover"], "next");
    assert_eq!(history["handovers"][1]["handover"], "first");
    t.ok(&["handover", "1", "3", "first"]);
    assert!(t.ok(&["context", "1"]).get("handovers").is_none());
    assert_eq!(
        t.ok(&["context", "2", "--history"])["handovers"],
        serde_json::json!([])
    );
    assert_eq!(t.ok(&["pending"]), serde_json::json!([]));
}

#[test]
fn areas_and_branches() {
    let t = Sandbox::new("areas");
    t.ok(&["workspace", "create", "work"]);
    t.ok(&["area", "create", "UI"]);
    t.fail(&["area", "create", " ui "]);
    t.fail(&["area", "create", "Uncategorized"]);
    t.ok(&["-w", "work", "area", "create", "UI"]);
    t.ok(&["-w", "work", "create", "Separate"]);
    t.fail(&["create", "Should roll back", "--area", "2"]);
    assert_eq!(t.ok(&["list"]), serde_json::json!([]));
    let root = t.ok(&["create", "Settings", "--area", "1"]);
    assert_eq!(root["id"], 2);
    t.ok(&["create", "Theme", "--parent", "2"]);
    let leaf = t.ok(&["create", "Contrast", "--parent", "3"]);
    assert_eq!(leaf["area"], "UI");
    t.fail(&["move", "2", "--parent", "4"]);
    t.fail(&["move", "2", "--parent", "02"]);
    t.fail(&["move", "2", "--parent", "1"]);
    t.fail(&["move", "2", "--area", "2"]);
    t.fail(&["area", "remove", "2"]);
    t.ok(&["area", "rename", "1", "Design"]);
    assert_eq!(t.ok(&["search", "Design"]).as_array().unwrap().len(), 3);
    t.ok(&["area", "create", "Core"]);
    t.ok(&["move", "3", "--area", "3"]);
    assert_eq!(t.ok(&["context", "4"])["topic"]["area"], "Core");
    assert!(t.ok(&["context", "3"])["topic"]["parent"].is_null());
    t.ok(&["move", "3", "--parent", "2"]);
    t.ok(&["retire", "2"]);
    assert_eq!(t.ok(&["context", "4"])["topic"]["area"], "Design");
    t.ok(&["area", "remove", "1"]);
    let result = t.ok(&["context", "4"]);
    assert!(result["topic"]["area"].is_null());
    assert_eq!(result["topic"]["parent"], 3);
    t.ok(&["move", "4", "--ungrouped"]);
    assert!(t.ok(&["context", "4"])["topic"]["parent"].is_null());
    assert_eq!(t.ok(&["area", "list"])[0]["name"], "Core");
}

#[test]
fn captured_sessions_are_bound_to_the_launch_topic() {
    let t = Sandbox::new("session-routing");
    t.ok(&["create", "Appearance"]);
    t.ok(&["create", "Keyboard"]);
    let capture = |topic: &str, thread: &str| {
        let result = Command::new(env!("CARGO_BIN_EXE_tracker"))
            .env("TRACKER_HOME", &t.0)
            .env("TRACKER_WORKSPACE", "other")
            .env("TRACKER_CODEX_TOPIC", "1")
            .env("TRACKER_LAUNCH_DIR", &t.0)
            .env("CODEX_THREAD_ID", thread)
            .args(["-w", "other", "context", topic, "--json"])
            .output()
            .unwrap();
        assert!(result.status.success());
    };
    let sid = "c6a9c5e0-5731-4d7e-91a6-c3eadbd9a3ea";
    capture("2", sid);
    capture("1", "invalid");
    assert_eq!(t.ok(&["sessions", "1"]), serde_json::json!([]));
    capture("1", sid);
    capture("1", sid);
    let history = t.ok(&["sessions", "1"]);
    assert_eq!(history.as_array().unwrap().len(), 1);
    assert_eq!(history[0]["session_id"], sid);
    assert_eq!(t.ok(&["sessions", "2"]), serde_json::json!([]));
    t.fail(&["start", "2", "--resume", "1", "--dry-run"]);
    t.fail(&["start", "1", "--resume", "1"]); // Different working directory
    t.ok(&["retire", "1"]);
    t.fail(&["start", "1", "--resume", "1", "--dry-run"]);
}
