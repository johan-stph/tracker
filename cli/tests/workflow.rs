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
