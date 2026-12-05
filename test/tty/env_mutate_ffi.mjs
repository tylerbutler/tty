export { getEnv } from "../tty_ffi.mjs";

export function withEnv(callback) {
  const env = process.env;
  const saved = ["NO_COLOR", "FORCE_COLOR", "COLORFGBG"].map(name => [
    name, Object.prototype.hasOwnProperty.call(env, name), env[name],
  ]);
  try {
    return callback();
  } finally {
    for (const [name, present, value] of saved) {
      if (present) env[name] = value;
      else delete env[name];
    }
  }
}

export function assertionFails(message, callback) {
  try {
    callback();
    return false;
  } catch (error) {
    if (error?.gleam_error === "assert" && error.message === message) return true;
    throw error;
  }
}

export function setEnv(name, value) {
  process.env[name] = value;
  return undefined;
}

export function unsetEnv(name) {
  delete process.env[name];
  return undefined;
}
