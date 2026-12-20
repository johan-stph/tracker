use anyhow::{Context, Result, ensure};
use std::{env, fs::File, io::Read, path::Path, process::Command};
use tracker_engine::Session;

fn uuid() -> Result<String> {
    let mut bytes = [0u8; 16];
    File::open("/dev/urandom")?.read_exact(&mut bytes)?;
    bytes[6] = (bytes[6] & 15) | 64;
    bytes[8] = (bytes[8] & 63) | 128;
    let hex = format!("{:032x}", u128::from_be_bytes(bytes));
    Ok(format!(
        "{}-{}-{}-{}-{}",
        &hex[..8],
        &hex[8..12],
        &hex[12..16],
        &hex[16..20],
        &hex[20..]
    ))
}

// The first context read runs inside the Codex thread, where its UUID is available.
// Never infer an ID by looking up the most recent session in a shared repository.
pub fn capture(s: &Session, w: &str, id: &str) {
    if env::var("TRACKER_CODEX_TOPIC").as_deref() != Ok(id)
        || env::var("TRACKER_WORKSPACE").as_deref() != Ok(w)
    {
        return;
    }
    if let (Ok(thread), Ok(folder)) = (env::var("CODEX_THREAD_ID"), env::var("TRACKER_LAUNCH_DIR"))
        && let Err(e) = s.remember(id, "codex", &folder, &thread)
    {
        eprintln!("Could not record Codex session: {e}")
    }
}

pub fn launch(
    s: &Session,
    w: &str,
    root: &Path,
    id: &str,
    assistant: &str,
    prompt: Option<&str>,
    resume: Option<&str>,
) -> Result<()> {
    // OS locks are released even if closing a terminal kills Tracker.
    let _guard = if env::var_os("CMUX_SURFACE_ID").is_some() {
        let path = root.join(format!("cmux-{}.lock", id.parse::<u64>()?));
        let lock = File::options().create(true).append(true).open(path)?;
        lock.try_lock()
            .context("This topic is already running in cmux")?;
        Some(lock)
    } else {
        None
    };
    let exe = env::current_exe()?;
    let mut paths = vec![exe.parent().unwrap().to_path_buf()];
    paths.extend(env::split_paths(&env::var_os("PATH").unwrap_or_default()));
    let mut command = Command::new(assistant);
    let cwd = env::current_dir()?;
    let folder = cwd.to_str().context("invalid working directory")?;
    command
        .env("PATH", env::join_paths(paths)?)
        .env("TRACKER_HOME", root.canonicalize()?)
        .env("TRACKER_WORKSPACE", w)
        .env_remove("CODEX_THREAD_ID")
        .env_remove("TRACKER_CODEX_TOPIC")
        .env_remove("TRACKER_LAUNCH_DIR");
    let mut known = None;
    if let Some(record) = resume {
        let saved = s.conversation(id, record)?;
        ensure!(
            saved["assistant"] == assistant && saved["directory"] == folder,
            "Resume requires the original assistant and working folder"
        );
        let sid = saved["session_id"]
            .as_str()
            .context("invalid session")?
            .to_owned();
        command
            .arg(if assistant == "codex" {
                "resume"
            } else {
                "--resume"
            })
            .arg(&sid);
        known = Some(sid);
    } else if assistant == "claude" {
        let sid = uuid()?;
        command.arg("--session-id").arg(&sid);
        known = Some(sid);
    } else {
        command
            .env("TRACKER_CODEX_TOPIC", id)
            .env("TRACKER_LAUNCH_DIR", folder);
    }
    if let Some(text) = prompt {
        if assistant == "codex" {
            command.arg("--");
        }
        command.arg(text);
    }
    let mut child = command
        .spawn()
        .with_context(|| format!("launching {assistant}"))?;
    let result = child.wait()?;
    ensure!(result.success(), "{assistant} exited with {result}");
    if let Some(sid) = known {
        s.remember(id, assistant, folder, &sid)?;
    }
    Ok(())
}
