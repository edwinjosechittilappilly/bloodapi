'use strict';

// The launcher invokes this only on its temporary workspace, never on the
// listener or store used by the ordinary wire and restore qualification.
const fs = require('node:fs');
const base = process.argv[2];

function change(file, edits) {
  let text = fs.readFileSync(file, 'utf8');
  for (const [from, to] of edits) {
    if (text.split(from).length !== 2) throw new Error(`Crash instrumentation anchor mismatch: ${file}`);
    text = text.replace(from, to);
  }
  fs.writeFileSync(file, text);
}

change(`${base}/qualification/listener.blood`, [
  ['priv fn receive(request: http.Request, path: str) -> http.Outcome needs { std.sys.Fs, std.sys.Clock }', 'priv fn receive(request: http.Request, path: str) -> http.Outcome needs { std.sys.Fs, std.sys.Clock, std.sys.Env, std.sys.Stdio }'],
  ['layer Inbox(path: str): http.Exchange needs { std.sys.Fs, std.sys.Clock, std.sys.Random }', 'layer Inbox(path: str): http.Exchange needs { std.sys.Fs, std.sys.Clock, std.sys.Random, std.sys.Env, std.sys.Stdio }'],
]);
change(`${base}/store/main.blood`, [
  ['pub fn admit(path: str, r: Record) -> Admission needs { std.sys.Fs }', `priv fn crash_barrier(point: str) needs { std.sys.Env, std.sys.Stdio } fails { bsqlite.Error } {
    if (std.sys.Env.arg(1u64) ?? "") != point { return () }
    try { std.sys.Stdio.write_out("\${point}\\n")? } catch { _ => fail bsqlite.Error.Io }
    let bytes = std.bytes.Bytes.new()
    let _ = try { std.sys.Stdio.read_in(mut bytes)? } catch { _ => fail bsqlite.Error.Io }
    fail bsqlite.Error.Corrupt
}
pub fn admit(path: str, r: Record) -> Admission needs { std.sys.Fs, std.sys.Env, std.sys.Stdio }`],
  ['        if result is .Conflict { let _ = db.exec("ROLLBACK")?; return result }\n        let _ = db.exec("COMMIT")?', '        if result is .Conflict { let _ = db.exec("ROLLBACK")?; return result }\n        if result is .Accepted { crash_barrier("pre")? }\n        let _ = db.exec("COMMIT")?\n        if result is .Accepted { crash_barrier("post")? }'],
  ['priv fn fixture(path: str, mode: str, identity: Option<str>) -> str needs { std.sys.Fs }', 'priv fn fixture(path: str, mode: str, identity: Option<str>) -> str needs { std.sys.Fs, std.sys.Env, std.sys.Stdio }'],
]);
