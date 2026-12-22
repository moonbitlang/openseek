name = "openseek_desktop/frontend"

version = "0.1.5"

import {
  "moonbitlang/moonbit365_workspace@0.2.0",
  "moonbitlang/openseek_protocol@0.7.0",
  "moonbit-community/cmark@0.4.20",
  "moonbit-community/fuzzy_match@0.2.6",
  "moonbit-community/rabbita@0.19.0",
  "moonbit-community/rui@0.5.4",
  "moonbit-community/office-viewer@0.3.4",
  "moonbitlang/docx2html@0.8.2",
  "moonbitlang/mbtexcel@0.4.0",
  "moonbitlang/pptx@0.4.2",
  "moonbitlang/editor@0.5.0",
  "bobzhang/codemirror-lang@0.3.2",
  "moonbitlang/x@0.5.10",
  "moonbitlang/openseek@0.9.5",
  "openseek_desktop/backend@0.1.5",
  "openseek_desktop@0.1.5",
  "moonbitlang/async@0.22.11",
  "moonbitlang/indexeddb@0.1.0",
}

license = "Apache-2.0"

description = "SeekMoon browser frontend for the OpenSeek desktop client."

warnings = "+implicit_impl_as_method+test_unqualified_package"

preferred_target = "js"

supported_targets = "js"
