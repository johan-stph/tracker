//! Narrow C boundary for the desktop actor. The engine owns all database operations.
use anyhow::{Result, bail};
use serde_json::Value;
use std::ffi::{CStr, CString, c_char};
use std::panic::{AssertUnwindSafe, catch_unwind};
use std::ptr::null_mut;
use tracker_engine::{Store, home};

fn dispatch(store: &Store, workspace: &str, request: &str) -> Result<Value> {
    let args: Vec<String> = serde_json::from_str(request)?;
    let fields = args.iter().map(String::as_str).collect::<Vec<_>>();
    match fields.as_slice() {
        ["acceptNewWorkspace", name, id, title, summary] => {
            return store.accept_new_workspace(name, id, title, summary);
        }
        ["intake"] => return store.intake(),
        ["receive", value, subject, scopes] => return store.receive(value, subject, scopes),
        ["suggest", id, value, error] => return store.suggest(id, value, error),
        ["dismiss", id, state] => return store.dismiss(id, *state == "restore"),
        ["person", raw] => return store.save_person(raw),
        ["spaces"] => return store.workspaces(),
        ["createWorkspace", name] => return store.create_workspace(name),
        _ => {}
    }
    let s = store.session(workspace)?;
    match fields.as_slice() {
        ["routing"] => s.routing(),
        ["accept", id, target, title, area, summary] => s.accept(id, target, title, area, summary),
        ["snapshot"] => s.snapshot(),
        ["area", id, name, parent] => s.save_area(id, name, Some(parent)),
        ["removeArea", id] => s.remove_area(id),
        ["create", title, area] => s.create(title, area),
        ["move", id, area] => s.move_topic(id, area),
        ["create", title] => s.create(title, ""),
        ["rename", id, title] => s.rename(id, title),
        ["handover", id, revision, value] => s.edit_handover(id, revision, value),
        ["context", id, kind, value, annotation] => s.change(id, kind, value, annotation),
        ["retireItem", id, item] => s.change(id, "retire-item", item, ""),
        ["link", id, kind, target] => s.link(id, kind, target),
        [op @ ("retire" | "restore"), id] => s.lifecycle(id, *op == "retire", ""),
        ["editItem", id, item, value, annotation] => s.edit_item(id, item, value, annotation),
        ["restoreItem", id, item] => s.restore_item(id, item),
        ["capture", kind, value, annotation] => s.capture(kind, value, annotation),
        [op @ ("file" | "promote"), id, target] => s.file_inbox(id, target, *op == "promote"),
        [op @ ("archive" | "unarchive"), id] => s.archive_inbox(id, *op == "archive"),
        _ => bail!("invalid desktop operation"),
    }
}

// No Rust panic crosses the ABI. Errors and results use the same allocator.
fn boundary<T>(error: &mut *mut c_char, failure: T, f: impl FnOnce() -> Result<T>) -> T {
    *error = null_mut();
    let message = match catch_unwind(AssertUnwindSafe(f)) {
        Ok(Ok(value)) => return value,
        Ok(Err(err)) => format!("{err:#}"),
        Err(_) => "Tracker engine panic".to_owned(),
    };
    *error = CString::new(message.replace('\0', "�")).unwrap().into_raw();
    failure
}

#[unsafe(no_mangle)]
pub extern "C" fn tracker_open(error: &mut *mut c_char) -> *mut Store {
    boundary(error, null_mut(), || {
        Ok(Box::into_raw(Box::new(Store::open(home()?)?)))
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn tracker_version(store: &Store, error: &mut *mut c_char) -> i64 {
    boundary(error, -1, || store.data_version())
}

/// # Safety
/// Both strings must be readable, NUL-terminated and valid for this call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tracker_call(
    store: &Store,
    workspace: *const c_char,
    request: *const c_char,
    error: &mut *mut c_char,
) -> *mut c_char {
    boundary(error, null_mut(), || {
        let workspace = unsafe { CStr::from_ptr(workspace) }.to_str()?;
        let request = unsafe { CStr::from_ptr(request) }.to_str()?;
        let result = dispatch(store, workspace, request)?;
        Ok(CString::new(serde_json::to_vec(&result)?)?.into_raw())
    })
}

/// # Safety
/// Pass a live handle returned by tracker_open exactly once, after its last use.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tracker_close(store: *mut Store) {
    drop(unsafe { Box::from_raw(store) });
}

/// # Safety
/// Pass a non-null result or error returned by this library exactly once.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tracker_free(result: *mut c_char) {
    drop(unsafe { CString::from_raw(result) });
}
