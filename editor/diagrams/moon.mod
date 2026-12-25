name = "moonbitlang/editor-diagrams"

version = "0.1.0"

license = "Apache-2.0"

description = "WasmGC browser diagram renderer module for the readonly MoonBit editor."

supported_targets = "wasm-gc"

preferred_target = "wasm-gc"

warnings = "+prefer_readonly_array+implicit_impl_as_method+test_unqualified_package"

import {
  "moonbit-community/diago@0.6.5",
  "moonbit-community/graphviz@0.1.11",
  "moonbit-community/mermaid@0.2.2",
  "moonbit-community/uml@0.4.4",
}
