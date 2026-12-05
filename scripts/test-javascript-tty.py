#!/usr/bin/env python3
"""Exercise the built FFI with real, independently driven controlling PTYs."""

import contextlib
import errno
import fcntl
import json
import os
from pathlib import Path
import pty
import select
import signal
import subprocess
import tempfile
import termios
import time


ROOT = Path(__file__).resolve().parent.parent
FFI = ROOT / "build/dev/javascript/tty/tty_ffi.mjs"
QUERY = b"\x1b]11;?\x07"
RESPONSE = b"\x1b]11;rgb:ffff/ffff/ffff"

PROBE = r"""
import fs from "node:fs";
import childProcess from "node:child_process";
import { syncBuiltinESMExports } from "node:module";
const [url, directory, scenario, stream, initialRaw, publicApi] = process.argv.slice(1);
const wait = new Int32Array(new SharedArrayBuffer(4));
const input = process.stdin;
// Node lazily creates its own output handle; exclude that from owned-FD leaks.
const output = process[stream];
if (initialRaw === "true") input.setRawMode(true);
if (scenario === "busy") input.on("data", () => {});
const before = {
  raw: input.isRaw,
  flowing: input.readableFlowing,
  data: input.listenerCount("data"),
  readable: input.listenerCount("readable"),
  descriptors: fs.readdirSync("/proc/self/fd").length,
  children: fs.readFileSync("/proc/self/task/" + process.pid + "/children", "utf8").trim(),
};
fs.writeFileSync(directory + "/ready", "");
while (!fs.existsSync(directory + "/go")) Atomics.wait(wait, 0, 0, 2);
const ffi = await import(url);
const tty = publicApi === "true" ? await import(new URL("./tty.mjs", url)) : undefined;
const selectedStream = tty && { stdin: new tty.Stdin(), stdout: new tty.Stdout(), stderr: new tty.Stderr() }[stream];
let first = true;
const nativeRaw = input.setRawMode;
if (scenario === "raw-failure" || scenario === "restore-failure") {
  input.setRawMode = function (mode) {
    if (first && ((scenario === "raw-failure" && mode) ||
                  (scenario === "restore-failure" && !mode))) {
      first = false;
      if (mode) nativeRaw.call(this, mode);
      throw Error("Injected native mode failure");
    }
    return nativeRaw.call(this, mode);
  };
}
const write = fs.writeSync;
const read = fs.readSync;
if (scenario === "write-failure") fs.writeSync = (fd, value, ...args) => {
  if (value === "\x1b]11;?\x07") throw Error("Injected query write failure");
  return write(fd, value, ...args);
};
if (scenario === "read-failure") fs.readSync = (fd, buffer, ...args) => {
  if (buffer.length === 1) throw Error("Injected query read failure");
  return read(fd, buffer, ...args);
};
const spawn = childProcess.spawnSync;
if (["setup-failure", "child-kill", "blocked-cleanup", "permanent-restore"].includes(scenario)) {
  childProcess.spawnSync = (file, args, options) => {
    if (scenario === "setup-failure" && args[0] === "-g") {
      throw Error("Injected snapshot failure");
    }
    if (file.endsWith("/stty") && args.length === 1 && args[0] !== "-g") {
      if (scenario === "permanent-restore") return { status: 1, signal: null };
      if (first && scenario === "child-kill") {
        first = false;
        return spawn("/bin/sh", ["-c", "kill -KILL $$"], options);
      }
      if (first && scenario === "blocked-cleanup") {
        first = false;
        fs.writeFileSync(directory + "/cleanup", "");
        return spawn("/bin/sh", [
          "-c", 'while [ ! -e "$1" ]; do sleep 0.01; done; exec "$2" "$3"',
          "--", directory + "/release", file, args[0],
        ], options);
      }
    }
    return spawn(file, args, options);
  };
}
syncBuiltinESMExports();
const start = performance.now();
let result;
let error;
try {
  if (tty) {
    const background = tty.query_background(selectedStream);
    if (background instanceof tty.Light) result = "light";
    else if (background instanceof tty.Dark) result = "dark";
    else if (background instanceof tty.Unknown) result = "unknown";
    else throw Error("Invalid public Background");
  } else {
    result = ffi.queryOsc11(scenario === "invalid" ? "unknown" : stream, 100);
  }
} catch (failure) {
  error = failure.message;
}
const elapsed = performance.now() - start;
const after = {
  raw: input.isRaw,
  flowing: input.readableFlowing,
  data: input.listenerCount("data"),
  readable: input.listenerCount("readable"),
  descriptors: fs.readdirSync("/proc/self/fd").length,
  children: fs.readFileSync("/proc/self/task/" + process.pid + "/children", "utf8").trim(),
};
if (scenario === "permanent-restore") {
  // A permanent failure must be distinct and poison the retained lease.
  if (!error?.includes("cleanup failed") ||
      ffi.queryOsc11(stream, 100) !== undefined) throw Error("Cleanup was hidden");
}
fs.writeFileSync(directory + "/result.tmp", JSON.stringify({
  result: result ?? null, error: error ?? null, elapsed, before, after,
  node: process.versions.node,
  unread: scenario === "ordinary-input" ? input.read()?.toString() : undefined,
}));
fs.renameSync(directory + "/result.tmp", directory + "/result");
// Keep the process alive so Node exit-mode reset cannot mask failed cleanup.
while (!fs.existsSync(directory + "/exit")) Atomics.wait(wait, 0, 0, 2);
// Release only the fixture's active-reader setup, after all state observations.
input.pause();
if (scenario === "busy") input.removeAllListeners("data");
"""

IMPORT_PROBE = r"""
import vm from "node:vm";
import fs from "node:fs";
const context = vm.createContext({});
let dynamicImports = 0;
async function load(url) {
  if (!url.startsWith("file:")) throw Error("Native dependency in processless graph");
  const module = new vm.SourceTextModule(fs.readFileSync(new URL(url), "utf8"), {
    context,
    identifier: url,
    initializeImportMeta: meta => { meta.url = url; },
    importModuleDynamically() {
      dynamicImports++;
      throw Error("Native import attempted without process");
    },
  });
  await module.link(specifier => load(new URL(specifier, url).href));
  return module;
}
const module = await load(processUrl);
await module.evaluate();
const ffi = module.namespace;
if ([ffi.stdinIsTty(), ffi.stdoutIsTty(), ffi.stderrIsTty()].some(Boolean) ||
    ffi.queryOsc11("stdout", 100) !== undefined || dynamicImports !== 0) {
  throw Error("Unsafe processless import");
}
Object.defineProperty(context, "process", { get() { throw Error("Denied runtime"); } });
if (ffi.stdinIsTty() || ffi.stdoutIsTty() || ffi.stderrIsTty() ||
    ffi.queryOsc11("stdout", 100) !== undefined) throw Error("Unsafe runtime getter");
console.log("Processless isolated module graph: Node " + process.versions.node);
"""


def run_case(directory, scenario, stream, initial_raw, deadline, public_api=False):
    with contextlib.ExitStack() as stack:
        case = Path(stack.enter_context(tempfile.TemporaryDirectory(dir=directory)))
        master, slave = pty.openpty()
        stack.callback(os.close, master)
        stack.callback(os.close, slave)
        descriptors = [slave, slave, slave]
        if scenario == "non-tty":
            descriptors[["stdin", "stdout", "stderr"].index(stream)] = \
                stack.enter_context(tempfile.TemporaryFile())
        if scenario == "different-tty":
            other_master, other_slave = pty.openpty()
            stack.callback(os.close, other_master)
            stack.callback(os.close, other_slave)
            descriptors[1] = other_slave

        def attach():
            os.setsid()
            fcntl.ioctl(slave, termios.TIOCSCTTY, 0)

        process = subprocess.Popen(
            ["node", "--input-type=module", "--eval", PROBE, FFI.as_uri(),
             str(case), scenario, stream, str(initial_raw).lower(),
             str(public_api).lower()],
            stdin=descriptors[0], stdout=descriptors[1], stderr=descriptors[2],
            cwd=ROOT, preexec_fn=attach,
        )
        output = bytearray()
        end = min(time.monotonic() + 12, deadline)
        before = None
        sent = False
        written_at = None
        cleanup_at = None
        try:
            while not (case / "result").exists():
                now = time.monotonic()
                if now >= end or process.poll() is not None:
                    raise AssertionError(
                        f"{scenario}/{stream}/{initial_raw}: child failed or timed out; "
                        f"{output.decode(errors='replace')}"
                    )
                if before is None and (case / "ready").exists():
                    before = termios.tcgetattr(slave)
                    (case / "go").touch()
                readable, _, _ = select.select([master], [], [], 0.002)
                if readable:
                    try:
                        output.extend(os.read(master, 65536))
                    except OSError as error:
                        if error.errno != errno.EIO:
                            raise
                if QUERY in output and written_at is None:
                    written_at = now
                if written_at is not None and not sent and now - written_at >= 0.02:
                    if scenario not in ["timeout", "read-failure"]:
                        payload = {
                            "st": RESPONSE + b"\x1b\\",
                            "dark": b"\x1b]11;rgb:00/00/00\x07",
                            "malformed": b"\x1b]11;bogus\x07",
                            "ordinary-input": b"x",
                            "trailing-input": RESPONSE + b"\x07tail\n",
                        }.get(scenario, RESPONSE + b"\x07")
                        os.write(master, payload)
                    sent = True
                if (case / "cleanup").exists():
                    if cleanup_at is None:
                        cleanup_at = now
                    if now - cleanup_at >= 0.2:
                        (case / "release").touch()
                    else:
                        assert not (case / "result").exists(), "Returned before cleanup acknowledgement"

            report = json.loads((case / "result").read_text())
            after = termios.tcgetattr(slave)
            assert before == after, f"Changed termios: {scenario}: {before} != {after}"
            time.sleep(0.02)
            assert after == termios.tcgetattr(slave), "Late terminal mutation after return"
            assert report["before"] == report["after"], f"Leaked Node state: {scenario}: {report}"
            success = scenario in ["bel", "st", "blocked-cleanup", "trailing-input"]
            expected = (RESPONSE + (b"\x1b\\" if scenario == "st" else b"\x07")).decode()
            if public_api:
                expected_background = {
                    "bel": "light", "st": "light", "dark": "dark",
                    "permanent-restore": None,
                }.get(scenario, "unknown")
                assert report["result"] == expected_background, report
                if scenario in ["bel", "st", "dark"]:
                    assert written_at is not None and sent, "Public query did not read a delayed reply"
                if scenario == "non-tty":
                    assert written_at is None, "Non-TTY public query wrote to terminal"
            elif success:
                assert written_at is not None and sent, "Response did not follow a real query write"
                assert report["result"] == expected, report
            elif scenario == "malformed":
                assert report["result"] == "\x1b]11;bogus\x07", report
            else:
                assert report["result"] is None, report
            if scenario == "permanent-restore":
                assert "cleanup failed" in report["error"], report
            else:
                assert report["error"] is None, report
            if scenario == "ordinary-input":
                assert report["unread"] == "x", report
            if scenario == "trailing-input":
                assert select.select([slave], [], [], 0.1)[0], "Trailing input lost"
                assert os.read(slave, 4096) == b"tail\n", "Consumed bytes after terminator"
            if scenario == "blocked-cleanup":
                assert report["elapsed"] >= 200, report
            print(
                f"Node {report['node']}: {'public' if public_api else 'transport'} "
                f"{scenario}/{stream}/raw={initial_raw}: "
                f"exact mode, idle reader and descriptors preserved",
                flush=True,
            )
            (case / "exit").touch()
            process.wait(timeout=3)
            assert process.returncode == 0
        finally:
            if process.poll() is None:
                # The child owns its session; terminate its helpers as well.
                os.killpg(process.pid, signal.SIGKILL)
            process.wait(timeout=3)


def main():
    deadline = time.monotonic() + 100
    subprocess.run(
        ["node", "--experimental-vm-modules", "--input-type=module", "--eval",
         "const processUrl = " + json.dumps(FFI.as_uri() + "?processless") + ";" + IMPORT_PROBE],
        check=True, timeout=10, cwd=ROOT,
    )
    with tempfile.TemporaryDirectory(prefix=".tty-js-pty-", dir=ROOT) as directory:
        for initial_raw in [False, True]:
            for stream in ["stdin", "stdout", "stderr"]:
                for scenario in ["bel", "st"]:
                    run_case(directory, scenario, stream, initial_raw, deadline)
        for initial_raw in [False, True]:
            for scenario in [
                "malformed", "timeout", "ordinary-input", "trailing-input", "invalid", "busy",
                "setup-failure", "write-failure", "read-failure", "child-kill",
                "blocked-cleanup", "permanent-restore", "different-tty",
            ]:
                run_case(directory, scenario, "stdout", initial_raw, deadline)
        for scenario in ["raw-failure", "restore-failure"]:
            run_case(directory, scenario, "stdout", False, deadline)
        for stream in ["stdin", "stdout", "stderr"]:
            run_case(directory, "non-tty", stream, False, deadline)
        for scenario in ["bel", "dark", "st", "malformed", "timeout", "permanent-restore"]:
            run_case(directory, scenario, "stdout", False, deadline, public_api=True)
        for stream in ["stdin", "stderr"]:
            run_case(directory, "st", stream, False, deadline, public_api=True)
        for stream in ["stdin", "stdout", "stderr"]:
            run_case(directory, "non-tty", stream, False, deadline, public_api=True)


def terminate(_signum, _frame):
    raise SystemExit("JavaScript PTY checks terminated")


if __name__ == "__main__":
    signal.signal(signal.SIGTERM, terminate)
    main()
