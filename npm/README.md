# @unmbt/moontide

Native-first CLI + MoonBit JS backend distribution of **moontide** for Node.js (>= 20) and Bun.

- **Native-first**: When a matching precompiled platform binary (`@unmbt/moontide-<os>-<arch>`) or `MOONTIDE_NATIVE_BIN` is present, `moontide` delegates directly to the native binary for `<15ms` cold start and `150k+ RPS` multi-worker load testing.
- **Zero-install JS fallback**: On platforms without a precompiled native binary—or when `MOONTIDE_BACKEND=js` is set, or when imported as a JS/TS SDK—`@unmbt/moontide` runs the MoonBit-compiled JS core (`dsl`, `engine`, `stats`, `reporter`, `runner`) directly on Node.js or Bun.

## Quick Start

```bash
# Node.js
npx @unmbt/moontide check examples/checkout.tide
npx @unmbt/moontide test examples/checkout.tide

# Bun
bunx @unmbt/moontide bench https://api.example.com/v1/ping -c 50 -z 10s
```

See the root [README](../README.mbt.md) and [ADR-006](../docs/decisions/006-native-first-and-npm-js-distribution.md) for architecture and roadmap details.
