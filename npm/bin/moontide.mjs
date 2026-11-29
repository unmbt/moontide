#!/usr/bin/env node
/**
 * @unmbt/moontide CLI launcher (Native-first with MoonBit JS backend fallback).
 *
 * Resolution order (see docs/decisions/006-native-first-and-npm-js-distribution.md):
 *   1. If MOONTIDE_BACKEND=js is set, run the MoonBit JS backend directly on Node.js / Bun.
 *   2. Otherwise, locate a precompiled native binary via MOONTIDE_NATIVE_BIN or
 *      optional platform package (@unmbt/moontide-<os>-<arch>) for maximum throughput
 *      and <15ms cold start.
 *   3. Fall back seamlessly to the MoonBit JS backend when no native binary is present.
 */

import { spawnSync } from "node:child_process";
import { existsSync } from "node:fs";
import { createRequire } from "node:module";
import process from "node:process";

const require = createRequire(import.meta.url);

function platformPackageName() {
  const key = `${process.platform}-${process.arch}`;
  const map = {
    "linux-x64": "@unmbt/moontide-linux-x64",
    "linux-arm64": "@unmbt/moontide-linux-arm64",
    "darwin-arm64": "@unmbt/moontide-darwin-arm64",
    "darwin-x64": "@unmbt/moontide-darwin-x64",
    "win32-x64": "@unmbt/moontide-win32-x64",
  };
  return map[key] ?? null;
}

function resolveNativeBinary() {
  const explicit = process.env.MOONTIDE_NATIVE_BIN;
  if (explicit && existsSync(explicit)) {
    return explicit;
  }
  const pkg = platformPackageName();
  if (!pkg) return null;
  const binName = process.platform === "win32" ? "moontide.exe" : "moontide";
  try {
    return require.resolve(`${pkg}/bin/${binName}`);
  } catch {
    return null;
  }
}

async function runJsBackend() {
  try {
    const mod = await import("../dist/index.mjs");
    if (typeof mod.runCli === "function") {
      const code = await mod.runCli(process.argv.slice(2));
      process.exit(typeof code === "number" ? code : 0);
    }
  } catch (err) {
    console.error("moontide (JS backend): Phase 0 spec skeleton — Milestone 1 JS bundle not built yet.");
    if (process.env.MOONTIDE_DEBUG) {
      console.error(err);
    }
    process.exit(1);
  }
}

const forceJs = process.env.MOONTIDE_BACKEND === "js";
const nativeBin = forceJs ? null : resolveNativeBinary();

if (nativeBin) {
  const result = spawnSync(nativeBin, process.argv.slice(2), { stdio: "inherit" });
  if (result.error) {
    await runJsBackend();
  } else {
    process.exit(result.status ?? 1);
  }
} else {
  await runJsBackend();
}
