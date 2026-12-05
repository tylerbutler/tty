// FFI for the JavaScript target.
//
// Runtime access can be absent (browsers, Workers) or throw (restricted
// runtimes). Only that unavailable-runtime boundary degrades to "not a TTY" /
// "env unset"; result construction remains outside the guarded env access.

import { Error as GleamError, Ok } from "./gleam.mjs";

export function responseLength(response) {
  return response.length;
}

function hasProcess() {
  return typeof process !== "undefined" && process !== null;
}

function streamIsTty(name) {
  try {
    return hasProcess() && process[name]?.isTTY === true;
  } catch {
    return false;
  }
}

export function stdinIsTty() {
  return streamIsTty("stdin");
}

export function stdoutIsTty() {
  return streamIsTty("stdout");
}

export function stderrIsTty() {
  return streamIsTty("stderr");
}

// Returns a Gleam Result(String, Nil), matching the Erlang FFI contract.
export function getEnv(name) {
  let value;
  try {
    value = hasProcess() ? process.env?.[name] : undefined;
  } catch {
    // Permission-denied env access is equivalent to an unavailable env.
    return new GleamError(undefined);
  }
  return typeof value === "string"
    ? new Ok(value)
    : new GleamError(undefined);
}

const OSC_11_QUERY = "\x1b]11;?\x07";
const MAX_OSC_RESPONSE_LENGTH = 25;
const oscLease = { owned: false, failed: false };

function supportedNode(runtime) {
  const version = /^(\d+)\./.exec(runtime?.versions?.node ?? "");
  return version !== null && Number(version[1]) >= 20 &&
    runtime.release?.name === "node" && !runtime.versions.bun &&
    ["linux", "darwin", "freebsd"].includes(runtime.platform);
}

// Conditional, non-static loading preserves processless imports and works on
// Node 20.0, before process.getBuiltinModule existed. Leave unavailable native
// facilities unsupported; importing the package never requires them.
let nativeModules;
try {
  if (hasProcess() && supportedNode(process)) {
    const prefix = "node:";
    const [fs, childProcess] = await Promise.all([
      import(prefix + "fs"),
      import(prefix + "child_process"),
    ]);
    nativeModules = { fs, childProcess };
  }
} catch {
  nativeModules = undefined;
}

function sameTerminal(left, right) {
  return left.isCharacterDevice() && right.isCharacterDevice() &&
    left.rdev === right.rdev && left.dev === right.dev && left.ino === right.ino;
}

function nativeOps(runtime) {
  if (!nativeModules) return undefined;
  const { fs, childProcess } = nativeModules;
  const executable = (name) => ["/bin/", "/usr/bin/"].map(path => path + name)
    .find(path => {
      try {
        fs.accessSync(path, fs.constants.X_OK);
        return true;
      } catch {
        return false;
      }
    });
  const stty = executable("stty");
  const ps = executable("ps");
  if (!stty || !ps || typeof SharedArrayBuffer !== "function" ||
      typeof Atomics?.wait !== "function") return undefined;
  const sleeper = new Int32Array(new SharedArrayBuffer(4));
  const command = (file, args, cleanup = false) => {
    const result = childProcess.spawnSync(file, args, {
      stdio: ["inherit", "pipe", "pipe"],
      encoding: "utf8",
      maxBuffer: 4096,
      ...(cleanup ? {} : { timeout: 1000, killSignal: "SIGKILL" }),
    });
    if (result.error || result.signal !== null || result.status !== 0) {
      throw new Error(`OSC terminal command failed: ${file}`, {
        cause: result.error,
      });
    }
    return result.stdout.trim();
  };
  const byte = new Uint8Array(1);
  let device;
  return {
    foreground() {
      const groups = command(ps, ["-o", "pgid=,tpgid=,tty=", "-p", String(runtime.pid)])
        .split(/\s+/);
      if (groups.length !== 3 || !/^\d+$/.test(groups[0]) ||
          groups[0] !== groups[1] || Number(groups[0]) <= 0 ||
          !/^[A-Za-z0-9][A-Za-z0-9/_-]*$/.test(groups[2])) return false;
      device = "/dev/" + groups[2];
      return true;
    },
    open() {
      return fs.openSync(device, fs.constants.O_RDWR | fs.constants.O_NONBLOCK);
    },
    matches(fd, streamName) {
      const terminal = fs.fstatSync(fd);
      return sameTerminal(terminal, fs.fstatSync(0)) &&
        sameTerminal(terminal, fs.fstatSync(["stdin", "stdout", "stderr"].indexOf(streamName)));
    },
    snapshot() {
      const mode = command(stty, ["-g"]);
      if (!/^(?:[0-9a-f]+(?::[0-9a-f]+)*|gfmt1:[^\s]+)$/i.test(mode)) {
        throw new Error("Unsupported OSC terminal mode snapshot");
      }
      return mode;
    },
    restore(mode) {
      command(stty, [mode], true);
    },
    verify(mode) {
      return command(stty, ["-g"], true) === mode;
    },
    write(fd, text) {
      if (fs.writeSync(fd, text, null, "utf8") !== text.length) {
        throw new Error("Incomplete OSC query write");
      }
    },
    read(fd) {
      try {
        return fs.readSync(fd, byte, 0, 1, null) === 1 ? byte[0] : undefined;
      } catch (error) {
        if (error.code === "EAGAIN" || error.code === "EWOULDBLOCK") return undefined;
        throw error;
      }
    },
    close(fd) {
      fs.closeSync(fd);
    },
    now: () => performance.now(),
    sleep: ms => Atomics.wait(sleeper, 0, 0, ms),
  };
}

function idleInput(input) {
  return input?.isTTY === true && typeof input.isRaw === "boolean" &&
    typeof input.setRawMode === "function" &&
    typeof input.listenerCount === "function" &&
    typeof input.unshift === "function" &&
    [null, false].includes(input.readableFlowing) && input.readableLength === 0 &&
    ["data", "readable"].every(event => input.listenerCount(event) === 0);
}

function readResponse(fd, timeoutMs, ops) {
  const deadline = ops.now() + timeoutMs;
  let response = "";
  while (ops.now() < deadline) {
    const byte = ops.read(fd);
    if (ops.now() >= deadline) return { response: undefined };
    if (byte === undefined) {
      ops.sleep(Math.min(1, Math.max(0, deadline - ops.now())));
      continue;
    }
    response += String.fromCharCode(byte);
    // Preserve ordinary input rather than consuming it as a malformed reply.
    if (response.length <= 5 && !"\x1b]11;".startsWith(response)) {
      return { response: undefined, unread: response };
    }
    if (byte === 7 || response.endsWith("\x1b\\")) return { response };
    if (response.length >= MAX_OSC_RESPONSE_LENGTH) return { response: undefined };
  }
  return { response: undefined };
}

// Test-only operation injection, analogous to the Erlang transport's ops.
export function queryOsc11WithOps(runtime, streamName, timeoutMs, ops, lease = oscLease) {
  let input;
  let previousRaw;
  try {
    if (!supportedNode(runtime) || !["stdin", "stdout", "stderr"].includes(streamName) ||
        !Number.isInteger(timeoutMs) || timeoutMs <= 0 || timeoutMs > 100 ||
        lease.owned || lease.failed || !ops) return undefined;
    input = runtime.stdin;
    if (!idleInput(input) || runtime[streamName]?.isTTY !== true) return undefined;
    previousRaw = input.isRaw;
  } catch {
    return undefined;
  }

  lease.owned = true;
  let fd;
  let mode;
  let mutated = false;
  let result;
  let failed = false;
  let cleanupError;
  try {
    if (!ops.foreground()) return undefined;
    fd = ops.open();
    if (!ops.matches(fd, streamName)) return undefined;
    mode = ops.snapshot();
    // Mark ownership before attempting mutation: a throwing operation may
    // already have changed the terminal.
    mutated = true;
    if (!previousRaw) input.setRawMode(true);
    ops.write(fd, OSC_11_QUERY);
    result = readResponse(fd, timeoutMs, ops);
  } catch {
    failed = true;
  } finally {
    if (fd !== undefined) {
      try {
        ops.close(fd);
      } catch (error) {
        cleanupError = error;
      }
    }
    if (mutated) {
      let restored = false;
      // A transient native restore failure gets an exact-mode fallback and
      // retry. Cleanup is synchronous and deliberately outside the deadline.
      for (let attempt = 0; attempt < 2 && !restored; attempt++) {
        try {
          if (!previousRaw) input.setRawMode(previousRaw);
        } catch {
          failed = true;
        }
        try {
          ops.restore(mode);
          restored = ops.verify(mode) && input.isRaw === previousRaw;
        } catch {
          failed = true;
        }
      }
      if (!restored) cleanupError = new Error("OSC terminal restoration could not be confirmed");
    }
    if (!cleanupError && result?.unread !== undefined) {
      try {
        input.unshift(Uint8Array.from(result.unread, character => character.charCodeAt(0)));
      } catch (error) {
        cleanupError = error;
      }
    }
    if (cleanupError) {
      // Never disguise failed cleanup as normal unsupported/Unknown. Retain
      // exclusivity: subsequent queries must not touch this terminal.
      lease.failed = true;
      throw new Error("OSC terminal cleanup failed; further queries disabled", { cause: cleanupError });
    }
    lease.owned = false;
  }
  return failed ? undefined : result?.response;
}

// The synchronous owner uses a separate nonblocking descriptor, not Node's
// event-loop reader. Replies can arrive after the write while JS is blocked.
// 100 ms bounds response acquisition only; confirmed cleanup can take longer.
export function queryOsc11(streamName, timeoutMs) {
  let runtime;
  let ops;
  try {
    runtime = hasProcess() ? process : undefined;
    if (!supportedNode(runtime)) return undefined;
    ops = nativeOps(runtime);
  } catch {
    return undefined;
  }
  return queryOsc11WithOps(runtime, streamName, timeoutMs, ops);
}

export function queryBackground(streamName, timeoutMs) {
  const response = queryOsc11(streamName, timeoutMs);
  return typeof response === "string" ? new Ok(response) : new GleamError(undefined);
}
