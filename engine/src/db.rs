//! Minimal SQLite binding. Statements never outlive their connection or argument buffers.
use anyhow::{Result, bail, ensure};
use serde_json::{Value, json};
use std::ffi::{CStr, CString, c_char, c_int, c_void};
use std::ptr::null_mut;
type Handle = *mut c_void;
#[link(name = "sqlite3")]
unsafe extern "C" {
    fn sqlite3_open(name: *const c_char, db: *mut Handle) -> c_int;
    fn sqlite3_close(db: Handle) -> c_int;
    fn sqlite3_errmsg(db: Handle) -> *const c_char;
    fn sqlite3_busy_timeout(db: Handle, ms: c_int) -> c_int;
    fn sqlite3_prepare_v2(
        db: Handle,
        sql: *const c_char,
        n: c_int,
        stmt: *mut Handle,
        tail: *mut *const c_char,
    ) -> c_int;
    fn sqlite3_finalize(stmt: Handle) -> c_int;
    fn sqlite3_bind_parameter_count(stmt: Handle) -> c_int;
    fn sqlite3_bind_text(
        stmt: Handle,
        i: c_int,
        s: *const c_char,
        n: c_int,
        destroy: Option<unsafe extern "C" fn(Handle)>,
    ) -> c_int;
    fn sqlite3_step(stmt: Handle) -> c_int;
    fn sqlite3_column_count(stmt: Handle) -> c_int;
    fn sqlite3_column_name(stmt: Handle, i: c_int) -> *const c_char;
    fn sqlite3_column_type(stmt: Handle, i: c_int) -> c_int;
    fn sqlite3_column_int64(stmt: Handle, i: c_int) -> i64;
    fn sqlite3_column_text(stmt: Handle, i: c_int) -> *const c_char;
}
pub struct Db(Handle);
struct Statement(Handle);
impl Drop for Statement {
    fn drop(&mut self) {
        unsafe {
            sqlite3_finalize(self.0);
        }
    }
}
impl Drop for Db {
    fn drop(&mut self) {
        unsafe {
            sqlite3_close(self.0);
        }
    }
}
fn string(p: *const c_char) -> Result<String> {
    ensure!(!p.is_null(), "SQLite allocation failed");
    // Called only on SQLite-owned, NUL-terminated text before stepping again.
    Ok(unsafe { CStr::from_ptr(p) }.to_str()?.into())
}
impl Db {
    pub fn open(path: &str) -> Result<Self> {
        let mut db = null_mut();
        let rc = unsafe { sqlite3_open(CString::new(path)?.as_ptr(), &mut db) };
        ensure!(!db.is_null(), "cannot open SQLite");
        let db = Self(db);
        db.check(rc)?;
        db.check(unsafe { sqlite3_busy_timeout(db.0, 5000) })?;
        Ok(db)
    }
    fn check(&self, rc: i32) -> Result<()> {
        if rc != 0 {
            bail!("{}", string(unsafe { sqlite3_errmsg(self.0) })?)
        }
        Ok(())
    }
    pub fn query(&self, sql: &str, args: &[&str]) -> Result<Vec<Value>> {
        let sql = CString::new(sql)?;
        let params = args
            .iter()
            .map(|s| CString::new(*s))
            .collect::<Result<Vec<_>, _>>()?;
        let mut s = null_mut();
        let mut rows = vec![];
        // SQLITE_STATIC borrows params. The statement guard drops before params on all exits.
        unsafe {
            self.check(sqlite3_prepare_v2(
                self.0,
                sql.as_ptr(),
                -1,
                &mut s,
                null_mut(),
            ))?;
            ensure!(!s.is_null(), "empty SQL");
            let _guard = Statement(s);
            ensure!(
                sqlite3_bind_parameter_count(s) as usize == params.len(),
                "invalid parameter count"
            );
            for (i, p) in params.iter().enumerate() {
                self.check(sqlite3_bind_text(s, i as i32 + 1, p.as_ptr(), -1, None))?;
            }
            loop {
                match sqlite3_step(s) {
                    100 => {
                        let mut row = json!({});
                        for i in 0..sqlite3_column_count(s) {
                            let name = string(sqlite3_column_name(s, i))?;
                            row[name] = match sqlite3_column_type(s, i) {
                                1 => json!(sqlite3_column_int64(s, i)),
                                5 => Value::Null,
                                _ => Value::String(string(sqlite3_column_text(s, i))?),
                            };
                        }
                        rows.push(row);
                    }
                    101 => return Ok(rows),
                    rc => self.check(rc)?,
                }
            }
        }
    }
    pub fn one(&self, sql: &str, args: &[&str]) -> Result<Value> {
        self.query(sql, args)?
            .pop()
            .ok_or_else(|| anyhow::anyhow!("no matching record in this workspace"))
    }
}
