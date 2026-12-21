name = "openseek_desktop/backend"

version = "0.1.5"

import {
  "moonbitlang/moon_workspace@0.1.0",
  "moonbitlang/github_workspace@0.1.3",
  "moonbitlang/openseek_connectors@0.1.0",
  "moonbitlang/openseek_schedules@0.1.0",
  "tonyfettes/url@0.3.5",
  "moonbitlang/jsonl@0.2.1",
  "moonbitlang/openseek_protocol@0.7.0",
  "moonbit-community/pty@0.4.4",
  "moonbitlang/x@0.5.10",
  "moonbitlang/async@0.22.11",
  "moonbitlang/moonback@0.9.0",
  "tonyfettes/xlog@0.5.1",
  "moonbitlang/openseek@0.9.3",
  "moonbitlang/pdflite@0.4.12",
  "openseek_desktop@0.1.5",
  "Yoorkin/multipart@0.2.2",
}

license = "Apache-2.0"

description = "SeekMoon desktop backend: the engine host, the host operations, and the remote transports, with no window toolkit."

warnings = "+implicit_impl_as_method+test_unqualified_package"

preferred_target = "native"

supported_targets = "native+wasm+js"
