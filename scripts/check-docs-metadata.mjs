import { readFileSync } from "node:fs";

const interfacePath = new URL(
  "../build/dev/docs/tty/package-interface.json",
  import.meta.url,
);
const packageInterface = JSON.parse(readFileSync(interfacePath, "utf8"));
const functions = packageInterface?.modules?.tty?.functions;
if (
  !functions ||
  typeof functions !== "object" ||
  Array.isArray(functions) ||
  Object.keys(functions).length === 0
) {
  throw new Error("tty must have a non-empty exported function map");
}

for (const [name, metadata] of Object.entries(functions)) {
  const implementations = metadata?.implementations;
  if (
    implementations?.["can-run-on-erlang"] !== true ||
    implementations?.["can-run-on-javascript"] !== true
  ) {
    throw new Error(`${name} must be documented as runnable on both targets`);
  }
}
