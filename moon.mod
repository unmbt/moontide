// Learn more about moon.mod configuration:
// https://docs.moonbitlang.com/en/latest/toolchain/moon/module.html
//
// To add a dependency, run this command in your terminal:
//   moon add moonbitlang/x

name = "unmbt/moontide"

version = "0.1.0"

readme = "README.mbt.md"

repository = "https://github.com/unmbt/moontide"

license = "MIT"

keywords = [
  "cli",
  "http",
  "testing",
  "benchmark",
  "load-testing",
  "hurl",
  "oha",
  "moonbit",
]

preferred_target = "native"

description = "Declarative API testing and high-concurrency load benchmarking tool written in MoonBit"

import {
  "unmbt/tui@0.10.2-dev.2",
}
