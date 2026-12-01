name = "openseek_desktop/frontend"

version = "0.1.5"

import {
  "moonbitlang/openseek_protocol@0.4.3",
  "moonbit-community/cmark@0.4.17",
  "moonbit-community/fuzzy_match@0.2.6",
  "moonbit-community/rabbita@0.17.0",
  "moonbit-community/rui@0.5.3",
  "moonbit-community/office-viewer@0.3.0",
  "moonbitlang/editor@0.4.6",
  "moonbitlang/x@0.5.7",
  "moonbitlang/openseek@0.8.1",
  "openseek_desktop/backend@0.1.5",
  "openseek_desktop@0.1.5",
  "moonbitlang/async@0.22.10",
  "moonbitlang/indexeddb@0.1.0",
}

license = "Apache-2.0"

description = "SeekMoon browser frontend for the OpenSeek desktop client."

warnings = "+implicit_impl_as_method+test_unqualified_package"

preferred_target = "js"

supported_targets = "js"
