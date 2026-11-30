#!/usr/bin/env node
import { spawnSync } from "node:child_process";
import { copyFileSync, mkdirSync, writeFileSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const __dirname = dirname(fileURLToPath(import.meta.url));
const npmDir = resolve(__dirname, "..");
const repoRoot = resolve(npmDir, "..");
const distDir = resolve(npmDir, "dist");

const res = spawnSync("moon", ["build", "js_sdk", "--target", "js", "--release"], {
  cwd: repoRoot,
  stdio: "inherit",
});
if (res.status !== 0) {
  process.exit(res.status ?? 1);
}

mkdirSync(distDir, { recursive: true });
const builtCore = resolve(repoRoot, "_build/js/release/build/js_sdk/js_sdk.js");
copyFileSync(builtCore, resolve(distDir, "core.mjs"));

const wrapper = `import { readFileSync, writeFileSync } from "node:fs";
import process from "node:process";
import * as core from "./core.mjs";

function installHostBridge() {
  if (!globalThis.__moontideHost) {
    globalThis.__moontideHost = {
      writeStdout: (text) => process.stdout.write(text),
      writeStderr: (text) => process.stderr.write(text),
      readText: (path) => readFileSync(path, "utf8"),
      readBinary: (path) => readFileSync(path),
      writeText: (path, content) => writeFileSync(path, content, "utf8"),
      getEnv: (name) => process.env[name],
      cwd: () => process.cwd(),
    };
  }
}

export function version() {
  return core.version();
}

export function checkSource(source, file = "<input>", vars = {}) {
  return JSON.parse(core.check_source_json(source, file, JSON.stringify(vars)));
}

export function formatSource(source, file = "<input>") {
  return JSON.parse(core.format_source_json(source, file));
}

export async function runTestSource(source, file = "<input>", vars = {}) {
  const raw = await core.run_test_source_json(source, file, JSON.stringify(vars));
  return JSON.parse(raw);
}

export async function runBenchSource(source, file = "<input>", options = {}) {
  const vars = options.vars ?? {};
  const concurrency = options.concurrency ?? 16;
  const maxIterations = options.requests ?? 0;
  const raw = await core.run_bench_source_json(
    source,
    file,
    JSON.stringify(vars),
    concurrency,
    maxIterations,
  );
  return JSON.parse(raw);
}

/**
 * Run the full MoonBit CLI (100% option & exit-code parity with Native CLI).
 */
export async function runCli(args) {
  installHostBridge();
  return await core.run_cli_json(JSON.stringify(args));
}
`;

writeFileSync(resolve(distDir, "index.mjs"), wrapper, "utf8");
console.log("Built @unmbt/moontide JS backend (100% CLI parity) -> npm/dist/index.mjs");
