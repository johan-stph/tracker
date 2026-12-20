use serde_json::Value;
use std::{
    fs,
    path::PathBuf,
    process::{Command, Output},
};
fn id(row: Value) -> String {
    let id = row["id"].as_str().unwrap();
    assert_eq!(id.len(), 36);
    assert_eq!(&id[14..15], "7");
    id.to_owned()
}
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
    let private = id(t.ok(&[
        "-w",
        "work",
        "track",
        "https://example.com/browse/T-12?x=y",
        "hidden",
    ])["matches"][0]
        .clone());
    let proposal = id(t.ok(&["-w", "work", "propose", &private, "note", "private"]));
    t.fail(&["context", &private]);
    t.fail(&["approve", &proposal]);
    t.fail(&["create", "no", "--parent", &private]);
    assert_eq!(t.ok(&["search", "T-12"]).as_array().unwrap().len(), 0);
    assert_eq!(
        t.ok(&["search", "T-12", "--all-workspaces"])[0]["workspace"],
        "work"
    );
    let tracked = t.ok(&["track", "T-12"]);
    assert_eq!(tracked["created"], true);
    let public = id(tracked["matches"][0].clone());
    t.fail(&["link", &public, "related", &private]);
    assert!(!t.ok(&["show", &public]).to_string().contains("alice"));
    t.ok(&["-w", "work", "retire", &private, "merged"]);
    let found = t.ok(&["-w", "work", "track", "T-12"]);
    assert_eq!(found["created"], false);
    assert!(found["matches"][0]["retired_at"].is_string());
    t.ok(&["-w", "work", "restore", &private]);
}
#[test]
fn review() {
    let t = Sandbox::new("review");

    let topic = id(t.ok(&["create", "child"]));
    let other = id(t.ok(&["create", "other"]));
    t.ok(&["link", &topic, "blocked-by", &other]);
    let p1 = id(t.ok(&["propose", &topic, "note", "don't forget 🦀"]));
    let p2 = id(t.ok(&["propose", &topic, "handover", "old"]));
    t.ok(&["add", &topic, "handover", "current"]);
    t.fail(&["approve", &p1, &p2]);
    assert_eq!(t.ok(&["pending"]).as_array().unwrap().len(), 2);
    t.ok(&["approve", &p1]);
    t.ok(&["reject", &p2]);
    let c = t.ok(&["context", &topic]);
    assert_eq!(c["connections"].as_array().unwrap().len(), 1);
    assert_eq!(c["topic"]["handover"], "current");
    assert_eq!(c["local"]["items"][0]["value"], "don't forget 🦀");
    let p3 = id(t.ok(&[
        "propose",
        &topic,
        "retire-item",
        c["local"]["items"][0]["id"].as_str().unwrap(),
    ]));
    t.ok(&["approve", &p3]);
    assert_eq!(
        t.ok(&["show", &topic])["local"]["items"]
            .as_array()
            .unwrap()
            .len(),
        0
    );
    assert!(t.ok(&["show", &topic, "--history"])["local"]["items"][0]["retired_at"].is_string());
}
#[test]
fn concurrent_ticket() {
    let t = Sandbox::new("race");
    std::thread::scope(|s| {
        let workers: Vec<_> = (0..8)
            .map(|_| s.spawn(|| t.ok(&["track", "T-42"])))
            .collect();
        let mut expected = None;
        for w in workers {
            let actual = id(w.join().unwrap()["matches"][0].clone());
            assert_eq!(&actual, expected.get_or_insert(actual.clone()))
        }
    });
    assert_eq!(t.ok(&["list"]).as_array().unwrap().len(), 1);
}
#[test]
fn backup() {
    let t = Sandbox::new("backup");
    let b = Sandbox::new("restore");
    let topic = id(t.ok(&["create", "fresh"]));
    let dir = t.ok(&["findings", &topic]);
    fs::write(
        PathBuf::from(dir.as_str().unwrap()).join("why.md"),
        "details",
    )
    .unwrap();
    t.ok(&["backup", b.0.to_str().unwrap()]);
    let c = b.ok(&["show", &topic]);
    assert_eq!(c["local"]["files"][0], "why.md");
    assert_eq!(c["topic"]["title"], "fresh");
    assert!(
        b.ok(&["start", &topic, "explain", "--dry-run"])["prompt"]
            .as_str()
            .unwrap()
            .contains(&format!("context {topic}"))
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
    let created = t.ok(&email);
    assert_eq!(created["created"], true);
    let entry = id(created["entry"].clone());
    assert_eq!(t.ok(&email)["created"], false);
    assert_eq!(t.ok(&["list"]), serde_json::json!([]));
    let topic = id(t.ok(&["create", "Pilot"]));
    assert!(
        !t.ok(&["context", &topic])
            .to_string()
            .contains("Pilot roster")
    );
    t.ok(&["workspace", "create", "work"]);
    assert_eq!(t.ok(&["-w", "work", "inbox"]), serde_json::json!([]));
    t.fail(&["-w", "work", "inbox", "promote", &entry, "Private"]);
    let other = id(t.ok(&["-w", "work", "create", "Different workspace"]));
    t.fail(&["inbox", "file", &entry, &other]);
    t.ok(&["retire", &topic]);
    t.fail(&["inbox", "file", &entry, &topic]);
    assert_eq!(t.ok(&["inbox"])[0]["annotation"], "Pilot roster");
    t.ok(&["restore", &topic]);
    assert_eq!(
        t.ok(&["inbox", "file", &entry, &topic])["item"]["kind"],
        "ref"
    );
    assert_eq!(
        t.ok(&["context", &topic])["local"]["items"][0]["annotation"],
        "Pilot roster"
    );
    t.fail(&["inbox", "promote", &entry, "Duplicate"]);
    assert_eq!(t.ok(&email)["entry"]["topic"], topic);
    assert_eq!(t.ok(&["inbox"]), serde_json::json!([]));
}

#[test]
fn inbox_archive_and_promote() {
    let t = Sandbox::new("inbox-archive");
    t.fail(&["inbox", "add", "handover", "no"]);
    t.fail(&["inbox", "add", "note", " "]);
    let entry = id(t.ok(&["inbox", "add", "note", "Follow up"])["entry"].clone());
    t.ok(&["inbox", "archive", &entry]);
    assert_eq!(t.ok(&["inbox"]), serde_json::json!([]));
    assert_eq!(
        t.ok(&["inbox", "list", "--archived"])[0]["value"],
        "Follow up"
    );
    t.fail(&["inbox", "promote", &entry, "Test"]);
    t.ok(&["inbox", "restore", &entry]);
    t.fail(&["inbox", "promote", &entry, " "]);
    let result = t.ok(&["inbox", "promote", &entry, "Test"]);
    let topic = id(result["topic"].clone());
    assert_eq!(result["item"]["value"], "Follow up");
    let start = t.ok(&["start", &topic, "Check approvals", "--dry-run"]);
    let prompt = start["prompt"].as_str().unwrap();
    assert!(prompt.contains(&format!("primary topic {topic}")));
    assert!(prompt.contains("User objective: Check approvals"));
    assert_eq!(t.ok(&["inbox"]), serde_json::json!([]));
}

#[test]
fn desktop_snapshot() {
    let t = Sandbox::new("desktop");
    t.ok(&["workspace", "create", "work"]);
    let private = id(t.ok(&["-w", "work", "create", "Private"]));
    t.ok(&["-w", "work", "inbox", "add", "note", "Private"]);
    let topic = id(t.ok(&["create", "Before"]));
    t.fail(&["rename", &private, "Cross workspace"]);
    t.fail(&["rename", &topic, " "]);
    t.ok(&["rename", &topic, "After"]);
    t.ok(&["handover", &topic, "0", "Saved"]);
    t.fail(&["handover", &topic, "0", "Stale"]);
    t.ok(&["add", &topic, "note", "--json"]);
    t.ok(&["propose", &topic, "note", "Review"]);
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
    let topic = id(t.ok(&["create", "Topic"]));
    let other = id(t.ok(&["create", "Other"]));
    t.ok(&["workspace", "create", "work"]);
    let shared = id(t.ok(&["workspace", "add", "repo", "old"]));
    t.ok(&["workspace", "edit-item", &shared, "new", "default"]);
    t.ok(&["workspace", "retire-item", &shared]);
    t.fail(&["-w", "work", "workspace", "restore-item", &shared]);
    t.fail(&["restore-item", &topic, &shared]);
    assert_eq!(
        t.ok(&["workspace", "show", "--history"])["shared"]["items"][0]["value"],
        "new"
    );
    t.ok(&["workspace", "restore-item", &shared]);
    let item = id(t.ok(&["add", &topic, "note", "original"]));
    t.fail(&["edit-item", &other, &item, "wrong"]);
    t.fail(&["edit-item", &topic, &item, " "]);
    t.ok(&["edit-item", &topic, &item, "fixed", "caption"]);
    t.ok(&["retire-item", &topic, &item]);
    t.fail(&["edit-item", &topic, &item, "hidden"]);
    t.fail(&["restore-item", &other, &item]);
    assert_eq!(
        t.ok(&["context", &topic])["local"]["items"],
        serde_json::json!([])
    );
    let restored = t.ok(&["restore-item", &topic, &item]);
    assert_eq!(restored["annotation"], "caption");
    assert_eq!(restored["value"], "fixed");
    t.fail(&["restore-item", &topic, &item]);
    t.ok(&["handover", &topic, "0", "first"]);
    t.ok(&["add", &topic, "handover", "next"]);
    t.fail(&["handover", &topic, &shared, "stale"]);
    t.ok(&["handover", &topic, "2", ""]);
    let history = t.ok(&["context", &topic, "--history"]);
    assert_eq!(history["topic"]["handover"], "");
    assert_eq!(history["handovers"][0]["handover"], "next");
    assert_eq!(history["handovers"][1]["handover"], "first");
    t.ok(&["handover", &topic, "3", "first"]);
    assert!(t.ok(&["context", &topic]).get("handovers").is_none());
    assert_eq!(
        t.ok(&["context", &other, "--history"])["handovers"],
        serde_json::json!([])
    );
    assert_eq!(t.ok(&["pending"]), serde_json::json!([]));
}

#[test]
fn nested_areas() {
    let t = Sandbox::new("areas");
    let ui = id(t.ok(&["area", "create", "UI"]));
    t.fail(&["area", "create", " ui "]);
    t.fail(&["area", "create", "Uncategorized"]);
    let child = id(t.ok(&["area", "create", "Settings", "--parent", &ui]));
    let theme = id(t.ok(&["area", "create", "Theme", "--parent", &child]));
    let leaf = id(t.ok(&["create", "Contrast", "--area", &theme]));
    assert_eq!(
        t.ok(&["context", &leaf])["topic"]["area"],
        "UI / Settings / Theme"
    );
    t.fail(&["area", "move", &ui, "--parent", &theme]);
    t.fail(&["area", "move", &ui, "--parent", &ui]);
    t.fail(&["area", "remove", &ui]);
    t.fail(&["create", "Child", "--parent", &leaf]);
    t.ok(&["workspace", "create", "work"]);
    let foreign = id(t.ok(&["-w", "work", "area", "create", "UI"]));
    t.fail(&["create", "Wrong", "--area", &foreign]);
    t.fail(&["area", "move", &ui, "--parent", &foreign]);
    t.fail(&["move", &leaf, "--area", &foreign]);
    t.ok(&["area", "rename", &ui, "Design"]);
    assert_eq!(t.ok(&["search", "Design"]).as_array().unwrap().len(), 1);
    t.ok(&["area", "move", &child, "--root"]);
    assert_eq!(t.ok(&["list"])[0]["area"], "Settings / Theme");
    t.ok(&["area", "remove", &theme]);
    assert!(t.ok(&["list"])[0]["area_id"].is_null());
    t.ok(&["move", &leaf, "--area", &ui]);
    t.ok(&["move", &leaf, "--ungrouped"]);
    assert!(t.ok(&["list"])[0]["area_id"].is_null());
}

#[test]
fn captured_sessions_are_bound_to_the_launch_topic() {
    let t = Sandbox::new("session-routing");
    let first = id(t.ok(&["create", "Appearance"]));
    let second = id(t.ok(&["create", "Keyboard"]));
    let capture = |topic: &str, thread: &str| {
        let result = Command::new(env!("CARGO_BIN_EXE_tracker"))
            .env("TRACKER_HOME", &t.0)
            .env("TRACKER_WORKSPACE", "other")
            .env("TRACKER_CODEX_TOPIC", &first)
            .env("TRACKER_LAUNCH_DIR", &t.0)
            .env("CODEX_THREAD_ID", thread)
            .args(["-w", "other", "context", topic, "--json"])
            .output()
            .unwrap();
        assert!(result.status.success());
    };
    let sid = "c6a9c5e0-5731-4d7e-91a6-c3eadbd9a3ea";
    capture(&second, sid);
    capture(&first, "invalid");
    assert_eq!(t.ok(&["sessions", &first]), serde_json::json!([]));
    capture(&first, sid);
    capture(&first, sid);
    let history = t.ok(&["sessions", &first]);
    assert_eq!(history.as_array().unwrap().len(), 1);
    let record = id(history[0].clone());
    assert_eq!(history[0]["session_id"], sid);
    assert_eq!(t.ok(&["sessions", &second]), serde_json::json!([]));
    t.fail(&["start", &second, "--resume", &record, "--dry-run"]);
    t.fail(&["start", &first, "--resume", &record]); // Different working directory
    t.ok(&["retire", &first]);
    t.fail(&["start", &first, "--resume", &record, "--dry-run"]);
}
