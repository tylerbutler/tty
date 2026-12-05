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
