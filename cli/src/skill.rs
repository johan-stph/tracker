use anyhow::{Context, Result, ensure};
use serde_json::{Value, json};
use std::{
    env, fs,
    io::{ErrorKind, Write},
    path::PathBuf,
};

pub const SKILL: &str = include_str!("../../skills/tracker/SKILL.md");

pub fn install() -> Result<Value> {
    let home = match env::var_os("CODEX_HOME").filter(|p| !p.is_empty()) {
        Some(dir) => PathBuf::from(dir),
        None => {
            PathBuf::from(env::var_os("HOME").context("set HOME or CODEX_HOME")?).join(".codex")
        }
    };
    let dir = home.join("skills/tracker");
    fs::create_dir_all(&dir).with_context(|| format!("creating {}", dir.display()))?;
    let path = dir.join("SKILL.md");
    let status = match fs::File::create_new(&path) {
        Ok(mut file) => {
            file.write_all(SKILL.as_bytes())?;
            "installed"
        }
        Err(e) if e.kind() == ErrorKind::AlreadyExists => {
            ensure!(
                fs::read(&path)? == SKILL.as_bytes(),
                "{} differs from the bundled skill. Move the existing file aside before reinstalling.",
                path.display()
            );
            "unchanged"
        }
        Err(e) => return Err(e).with_context(|| format!("creating {}", path.display())),
    };
    Ok(json!({"path":path,"status":status}))
}
