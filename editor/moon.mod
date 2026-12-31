name = "moonbitlang/editor"

version = "0.6.0"

readme = "README.md"

repository = "https://github.com/moonbitlang/openseek"

license = "Apache-2.0"

keywords = [ "editor", "moonbit", "readonly", "syntax-highlighting" ]

description = "Readonly MoonBit code viewer harness inspired by Monaco and CodeMirror."

supported_targets = "+js+native+wasm"

preferred_target = "js"

warnings = "+prefer_readonly_array+implicit_impl_as_method+test_unqualified_package+unnecessary_annotation"

import {
  "moonbit-community/cmark@0.4.20",
  "kokic/katex-parser@0.7.4",
  "moonbit-community/moondiff@0.1.5",
  "moonbit-community/prettyprinter@0.4.12",
  "moonbit-community/casefold@0.1.7",
  "moonbit-community/diago@0.6.5",
  "moonbitlang/async@0.22.11",
  "moonbit-community/rabbita@0.19.0",
  "moonbitlang/x@0.5.10",
  "moonbit-community/uml@0.4.4",
  "bobzhang/codemirror-lang@0.3.2",
  "moonbit-community/graphviz@0.1.11",
}
