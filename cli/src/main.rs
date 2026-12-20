use anyhow::{Context, Result, bail, ensure};
use serde_json::{Value, json};
use std::env;
mod conversation;
use tracker_engine::{Store, home};
const HELP: &str = include_str!("help.txt");
mod skill;
use skill::SKILL;
fn render(v: &Value, indent: usize) {
    let pad = " ".repeat(indent);
    match v {
        Value::Array(a) => {
            for item in a {
                render(item, indent)
            }
        }
        Value::Object(o) => {
            let mut fields = Vec::new();
            for (k, v) in o {
                if v.is_null() || v == "" || v.is_object() || v.is_array() {
                    continue;
                }
                if let Some(s) = v.as_str() {
                    fields.push(format!("{k}={s}"))
                } else {
                    fields.push(format!("{k}={v}"))
                }
            }
            if !fields.is_empty() {
                println!("{pad}{}", fields.join("  "));
            }
            for (k, v) in o {
                if v.is_object() || v.as_array().is_some_and(|a| !a.is_empty()) {
                    println!("{pad}{k}");
                    render(v, indent + 2)
                }
            }
        }
        Value::String(s) => println!("{pad}{s}"),
        _ => println!("{pad}{v}"),
    }
}
fn run() -> Result<()> {
    let mut args = env::args().skip(1).collect::<Vec<_>>();
    let mut w = env::var("TRACKER_WORKSPACE").unwrap_or("other".into());
    let mut machine = false;
    while let Some(a) = args.first() {
        match a.as_str() {
            "-w" | "--workspace" => {
                w = args.get(1).context("missing workspace")?.clone();
                args.drain(..2);
            }
            "--json" => {
                machine = true;
                args.remove(0);
            }
            _ => break,
        }
    }
    if !machine && args.last().is_some_and(|x| x == "--json") {
        args.pop();
        machine = true;
    }
    let a = args.iter().map(String::as_str).collect::<Vec<_>>();
    match &a[..] {
        [] | ["help" | "--help" | "-h"] => {
            print!("{HELP}");
            return Ok(());
        }
        ["--version"] => {
            println!("tracker {}", env!("CARGO_PKG_VERSION"));
            return Ok(());
        }
        ["skill", "install"] => {
            let result = skill::install()?;
            if machine {
                println!("{result}")
            } else {
                render(&result, 0)
            }
            return Ok(());
        }
        ["completions", shell] => {
            let words = "skill workspace area move inbox snapshot rename handover list track create search show context add edit-item restore-item retire-item link retire restore findings propose pending approve reject sessions start backup completions";
            match *shell {
                "bash" => println!("complete -W '{words}' tracker"),
                "zsh" => println!("compdef '_arguments \"1:command:({words})\"' tracker"),
                _ => bail!("expected bash or zsh"),
            };
            return Ok(());
        }
        _ => (),
    }
    let root = home()?;
    let store = Store::open(root.clone())?;
    let result = match &a[..] {
        ["workspace", "create", name] => store.create_workspace(name)?,
        ["workspace", "list"] => store.workspaces()?,
        ["backup", dest] => store.backup((*dest).into())?,
        _ => {
            let s = store.session(&w)?;
            match &a[..] {
                ["area", "list"] => s.areas()?,
                ["area", "create", name] => s.save_area("", name, None)?,
                ["area", "rename", id, name] if !id.is_empty() => s.save_area(id, name, None)?,
                ["area", "remove", id] => s.remove_area(id)?,
                ["area", "create", name, "--parent", parent] if !parent.is_empty() => {
                    s.save_area("", name, Some(parent))?
                }
                ["area", "move", id, "--parent", parent] if !parent.is_empty() => {
                    s.move_area(id, parent)?
                }
                ["area", "move", id, "--root"] => s.move_area(id, "")?,
                ["move", id, "--area", area] if !area.is_empty() => s.move_topic(id, area)?,
                ["move", id, "--ungrouped"] => s.move_topic(id, "")?,
                ["create", title, "--area", area] if !area.is_empty() => s.create(title, area)?,
                ["snapshot"] => s.snapshot()?,
                ["rename", id, title] => s.rename(id, title)?,
                ["handover", id, revision, value] => s.edit_handover(id, revision, value)?,
                ["inbox"] | ["inbox", "list"] => s.inbox(false)?,
                ["inbox", "list", "--archived"] => s.inbox(true)?,
                ["inbox", "add", kind, value, ann @ ..] if ann.len() <= 1 => {
                    s.capture(kind, value, ann.first().unwrap_or(&""))?
                }
                ["inbox", "file" | "promote", id, target] => {
                    s.file_inbox(id, target, a[1] == "promote")?
                }
                ["inbox", "archive" | "restore", id] => s.archive_inbox(id, a[1] == "archive")?,
                ["workspace", "show"] | ["workspace", "show", "--history"] => {
                    s.context("", a.len() == 3)?
                }
                ["workspace", "edit-item", item, value, ann @ ..] if ann.len() <= 1 => {
                    s.edit_item("", item, value, ann.first().unwrap_or(&""))?
                }
                ["workspace", "restore-item", item] => s.restore_item("", item)?,
                ["edit-item", id, item, value, ann @ ..] if !id.is_empty() && ann.len() <= 1 => {
                    s.edit_item(id, item, value, ann.first().unwrap_or(&""))?
                }
                ["restore-item", id, item] if !id.is_empty() => s.restore_item(id, item)?,
                ["workspace", "add", kind, v, ann @ ..] if ann.len() <= 1 => {
                    s.change("", kind, v, ann.first().unwrap_or(&""))?
                }
                ["workspace", "retire-item", item] => s.change("", "retire-item", item, "")?,
                ["list"] | ["list", "--all"] => s.list(a.len() == 2)?,
                ["search", q] | ["search", q, "--all-workspaces"] => s.search(q, a.len() == 3)?,
                ["track", p] | ["track", p, _] => s.track(p, a.get(2).unwrap_or(p))?,
                ["create", title] => s.create(title, "")?,
                ["show" | "context", id] | ["show" | "context", id, "--history"] => {
                    let out = s.context(id, a.len() == 3)?;
                    if a[0] == "context" {
                        conversation::capture(&s, &w, id);
                    }
                    out
                }
                ["add" | "propose", id, k, v, ann @ ..] if ann.len() <= 1 => {
                    ensure!(!id.is_empty(), "topic required");
                    let note = ann.first().unwrap_or(&"");
                    if a[0] == "add" {
                        s.change(id, k, v, note)?
                    } else {
                        s.propose(id, k, v, note)?
                    }
                }
                ["retire-item", id, item] if !id.is_empty() => {
                    s.change(id, "retire-item", item, "")?
                }
                ["link", id, k, target] => s.link(id, k, target)?,
                ["retire", id] | ["retire", id, _] => {
                    s.lifecycle(id, true, a.get(2).unwrap_or(&""))?
                }
                ["restore", id] => s.lifecycle(id, false, "")?,
                ["pending"] | ["pending", _] => s.pending(a.get(1).unwrap_or(&""))?,
                ["approve" | "reject", _, ..] => s.review(&args[1..], a[0] == "approve")?,
                ["findings"] | ["findings", _] => json!(s.findings(a.get(1).unwrap_or(&""))?),
                ["sessions", id] if !id.is_empty() => s.conversations(id)?,
                ["start", args @ ..] => {
                    let (assistant, id, tail) = match args {
                        ["--assistant", name @ ("codex" | "claude"), id, tail @ ..] => {
                            (*name, id, tail)
                        }
                        ["--assistant", ..] => bail!("expected --assistant codex|claude ID"),
                        [id, tail @ ..] => ("codex", id, tail),
                        [] => bail!("missing topic ID"),
                    };
                    let (resume, tail) = match tail {
                        ["--resume", record, rest @ ..] => (Some(*record), rest),
                        _ => (None, tail),
                    };
                    let dry = tail.last() == Some(&"--dry-run");
                    ensure!(tail.len() <= 1 + usize::from(dry), "quote the objective");
                    let objective = tail
                        .first()
                        .filter(|x| **x != "--dry-run")
                        .copied()
                        .unwrap_or("Summarize where we left off and ask what to do next.");
                    let topic = s.context(id, false)?;
                    ensure!(
                        !id.is_empty() && topic["topic"]["retired_at"].is_null(),
                        "select an active topic"
                    );
                    let exe = env::current_exe()?;
                    let prompt = format!(
                        "Tracker session instructions:\n{SKILL}\nUse the tracker binary at {}. Stay in workspace {w}, primary topic {id}. First run tracker -w {w} context {id} --json.\nUser objective: {objective}",
                        exe.display()
                    );
                    if dry {
                        if let Some(record) = resume {
                            s.conversation(id, record)?
                        } else {
                            json!({"prompt":prompt})
                        }
                    } else {
                        let send_prompt = resume.is_none() || !tail.is_empty();
                        conversation::launch(
                            &s,
                            &w,
                            &root,
                            id,
                            assistant,
                            send_prompt.then_some(prompt.as_str()),
                            resume,
                        )?;
                        return Ok(());
                    }
                }
                _ => bail!("invalid arguments, see tracker --help"),
            }
        }
    };
    if machine {
        println!("{result}")
    } else if result.as_array().is_some_and(Vec::is_empty) {
        println!("No results.")
    } else {
        render(&result, 0)
    }
    Ok(())
}
fn main() {
    if let Err(err) = run() {
        eprintln!("tracker: {err:#}");
        std::process::exit(1)
    }
}
