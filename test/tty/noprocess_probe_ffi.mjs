import { Error as GleamError, Ok } from "../gleam.mjs";
import { getEnv, queryOsc11, stdinIsTty, stdoutIsTty, stderrIsTty } from "../tty_ffi.mjs";

const streams = ["stdin", "stdout", "stderr"];
const probes = [stdinIsTty, stdoutIsTty, stderrIsTty];

// Probes run synchronously, restoring even an accessor-backed process global.
function withProcess(descriptor, check) {
  const saved = Object.getOwnPropertyDescriptor(globalThis, "process");
  try {
    if (descriptor === null) {
      delete globalThis.process;
    } else {
      Object.defineProperty(globalThis, "process", {
        configurable: true,
        ...descriptor,
      });
    }
    return check();
  } finally {
    if (saved) Object.defineProperty(globalThis, "process", saved);
    else delete globalThis.process;
  }
}

function isUnavailable() {
  return getEnv("PATH") instanceof GleamError &&
    probes.every(probe => probe() === false) &&
    queryOsc11("stdout", 100) === undefined;
}

export function degradesWithoutProcess() {
  return withProcess(null, isUnavailable) &&
    [undefined, null, {}].every(value =>
      withProcess({ value }, isUnavailable)
    );
}

export function withUnavailableProcess(check) {
  withProcess(null, () => check(false));
  for (const value of [undefined, null, {}]) {
    withProcess({ value }, () => check(false));
  }
  const ttyStreams = Object.fromEntries(
    streams.map(name => [name, { isTTY: true }]),
  );
  withProcess({ value: ttyStreams }, () => check(true));
  return undefined;
}

export function withNonTtyProcess(check) {
  let transportAccessed = false;
  const runtime = Object.fromEntries(
    streams.map(name => [name, { isTTY: false }]),
  );
  Object.defineProperty(runtime, "versions", {
    get() {
      transportAccessed = true;
      throw new Error("Non-TTY query reached the transport");
    },
  });
  const result = withProcess({ value: runtime }, check);
  if (transportAccessed) throw new Error("Non-TTY guard did not skip the transport");
  return result;
}

export function streamUsesStrictBoolean() {
  return [true, false, undefined, null, 0, 1, "true", {}, []].every(isTTY =>
    withProcess({
      value: Object.fromEntries(streams.map(name => [name, { isTTY }])),
    }, () => probes.every(probe => probe() === (isTTY === true)))
  );
}

function denied() {
  throw new Error("Runtime access denied");
}

export function degradesWhenRuntimeAccessThrows() {
  const streamGetter = Object.fromEntries(
    streams.map(name => [name, { get: denied }]),
  );
  const ttyGetter = Object.fromEntries(streams.map(name => [
    name, Object.defineProperty({}, "isTTY", { get: denied }),
  ]));
  const envGetter = Object.defineProperty({}, "env", { get: denied });
  const envValueGetter = { env: Object.defineProperty({}, "PATH", { get: denied }) };
  return withProcess({ get: denied }, isUnavailable) &&
    [Object.defineProperties({}, streamGetter), ttyGetter, envGetter, envValueGetter]
      .every(value => withProcess({ value }, isUnavailable));
}

export function envLookupPreservesStringContract() {
  return ["", "value", "\u00e9"].every(value =>
    withProcess({ value: { env: { TTY_TEST: value } } }, () => {
      const result = getEnv("TTY_TEST");
      return result instanceof Ok && result[0] === value;
    })
  ) && [undefined, null, {}, { TTY_TEST: 1 }, { TTY_TEST: false }].every(env =>
    withProcess({ value: { env } }, () =>
      getEnv("TTY_TEST") instanceof GleamError
    )
  );
}
