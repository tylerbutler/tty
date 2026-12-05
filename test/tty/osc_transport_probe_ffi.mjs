import assert from "node:assert/strict";
import { queryOsc11WithOps } from "../tty_ffi.mjs";

const RESPONSE = "\x1b]11;rgb:ffff/ffff/ffff";

function fixture({ initialRaw = false, response = RESPONSE + "\x07", delay = 5 } = {}) {
  const calls = [];
  const lease = { owned: false, failed: false };
  let time = 0;
  let written;
  let remaining = [];
  let physicalRaw = initialRaw;
  let open = false;
  const unread = [];
  const stdin = {
    isTTY: true,
    isRaw: initialRaw,
    readableFlowing: null,
    readableLength: 0,
    listenerCount: () => 0,
    unshift: bytes => unread.push(...bytes),
    setRawMode(mode) {
      calls.push(`raw:${mode}`);
      this.isRaw = mode;
      physicalRaw = mode;
    },
  };
  const runtime = {
    release: { name: "node" },
    versions: { node: "20.0.0" },
    platform: "linux",
    stdin,
    stdout: { isTTY: true },
    stderr: { isTTY: true },
  };
  const ops = {
    foreground() { calls.push("foreground"); return true; },
    open() { calls.push("open"); open = true; return 10; },
    matches() { calls.push("matches"); return true; },
    snapshot() { calls.push("snapshot"); return String(physicalRaw); },
    restore(mode) { calls.push("restore"); physicalRaw = mode === "true"; },
    verify(mode) { calls.push("verify"); return String(physicalRaw) === mode; },
    close() { calls.push("close"); open = false; },
    write(_fd, text) {
      calls.push("write");
      assert.equal(text, "\x1b]11;?\x07");
      written = time;
      // No response is available before the query has been written.
      remaining = Array.from(response, character => character.charCodeAt(0));
    },
    read() {
      assert.notEqual(written, undefined);
      assert.equal(open, true);
      return time >= written + delay ? remaining.shift() : undefined;
    },
    now: () => time,
    sleep: ms => { time += ms; },
  };
  return {
    runtime, ops, calls, lease, stdin, unread,
    query: (stream = "stdout", timeout = 100) =>
      queryOsc11WithOps(runtime, stream, timeout, ops, lease),
    safe() {
      assert.equal(physicalRaw, initialRaw);
      assert.equal(stdin.isRaw, initialRaw);
      assert.equal(open, false);
      assert.equal(lease.owned, false);
    },
    advance: ms => { time += ms; },
    remaining: () => remaining,
  };
}

export function rejectsUnsupportedTransportsWithoutMutation() {
  const edits = [
    f => { f.runtime.versions.node = "19.9.0"; },
    f => { f.runtime.release.name = "other"; },
    f => { f.runtime.platform = "win32"; },
    f => { f.stdin.isTTY = 1; },
    f => { f.runtime.stdout.isTTY = false; },
    f => { delete f.stdin.setRawMode; },
    f => { f.stdin.readableFlowing = true; },
    f => { f.stdin.readableLength = 1; },
    f => { f.stdin.listenerCount = () => 1; },
    f => { Object.defineProperty(f.stdin, "isRaw", { get() { throw Error("denied"); } }); },
    f => { Object.defineProperty(f.runtime, "stdin", { get() { throw Error("denied"); } }); },
  ];
  for (const edit of edits) {
    const f = fixture();
    edit(f);
    assert.equal(f.query(), undefined);
    assert.deepEqual(f.calls, []);
  }
  for (const [stream, timeout] of [["unknown", 100], ["stdout", 0], ["stdout", 101], ["stdout", 1.5]]) {
    const f = fixture();
    assert.equal(f.query(stream, timeout), undefined);
    assert.deepEqual(f.calls, []);
  }
  for (const operation of ["foreground", "matches"]) {
    const f = fixture();
    f.ops[operation] = () => false;
    assert.equal(f.query(), undefined);
    assert(!f.calls.some(call => call.startsWith("raw:")));
    f.safe();
  }
  return true;
}

export function readsTerminatedResponsesAndRestoresMode() {
  for (const initialRaw of [false, true]) {
    for (const stream of ["stdin", "stdout", "stderr"]) {
      for (const terminator of ["\x07", "\x1b\\"]) {
        const f = fixture({ initialRaw, response: RESPONSE + terminator + "tail" });
        assert.equal(f.query(stream), RESPONSE + terminator);
        assert.equal(String.fromCharCode(...f.remaining()), "tail");
        assert(f.calls.indexOf("snapshot") < f.calls.indexOf("write"));
        assert(f.calls.indexOf("close") < f.calls.indexOf("restore"));
        assert.equal(f.calls.at(-1), "verify");
        f.safe();
      }
    }
  }
  const typed = fixture({ response: "x" });
  assert.equal(typed.query(), undefined);
  assert.deepEqual(typed.unread, [120]);
  typed.safe();
  const malformed = fixture({ response: "\x1b]11;bogus\x07" });
  assert.equal(malformed.query(), "\x1b]11;bogus\x07");
  malformed.safe();
  return true;
}

export function restoresModeOnEveryFailure() {
  for (const operation of ["open", "snapshot", "write", "read"]) {
    const f = fixture();
    f.ops[operation] = () => { throw Error(operation); };
    assert.equal(f.query(), undefined);
    f.safe();
  }
  const rawFailure = fixture();
  const setRaw = rawFailure.stdin.setRawMode;
  rawFailure.stdin.setRawMode = function (mode) {
    setRaw.call(this, mode);
    if (mode) throw Error("changed mode before throwing");
  };
  assert.equal(rawFailure.query(), undefined);
  rawFailure.safe();

  for (const operation of ["restore", "verify"]) {
    const f = fixture();
    const original = f.ops[operation];
    let first = true;
    f.ops[operation] = (...args) => {
      if (first) { first = false; throw Error("transient cleanup failure"); }
      return original(...args);
    };
    assert.equal(f.query(), undefined);
    f.safe();
  }
  const nodeRestoreFailure = fixture();
  const original = nodeRestoreFailure.stdin.setRawMode;
  let failOnce = true;
  nodeRestoreFailure.stdin.setRawMode = function (mode) {
    if (!mode && failOnce) { failOnce = false; throw Error("restore failed"); }
    original.call(this, mode);
  };
  assert.equal(nodeRestoreFailure.query(), undefined);
  nodeRestoreFailure.safe();

  for (const operation of ["restore", "verify", "close"]) {
    const f = fixture();
    f.ops[operation] = () => { throw Error("permanent cleanup failure"); };
    assert.throws(() => f.query(), /cleanup failed/);
    assert.equal(f.lease.owned, true);
    assert.equal(f.lease.failed, true);
    const count = f.calls.length;
    assert.equal(f.query(), undefined);
    assert.equal(f.calls.length, count);
  }
  return true;
}

export function responseDeadlineAndCleanupOwnership() {
  const timeout = fixture({ delay: 101 });
  assert.equal(timeout.query(), undefined);
  timeout.safe();

  const oversized = fixture({ response: "\x1b]11;" + "x".repeat(30) });
  assert.equal(oversized.query(), undefined);
  oversized.safe();

  const slowSetup = fixture({ delay: 20 });
  const snapshot = slowSetup.ops.snapshot;
  slowSetup.ops.snapshot = () => { slowSetup.advance(200); return snapshot(); };
  assert.equal(slowSetup.query(), RESPONSE + "\x07");
  slowSetup.safe();

  const blockedCleanup = fixture();
  const restore = blockedCleanup.ops.restore;
  blockedCleanup.ops.restore = mode => {
    assert.equal(blockedCleanup.lease.owned, true);
    assert.equal(blockedCleanup.query(), undefined);
    blockedCleanup.advance(200);
    return restore(mode);
  };
  assert.equal(blockedCleanup.query(), RESPONSE + "\x07");
  blockedCleanup.safe();

  const late = fixture();
  const read = late.ops.read;
  late.ops.read = () => { const value = read(); late.advance(101); return value; };
  assert.equal(late.query(), undefined);
  late.safe();
  return true;
}
