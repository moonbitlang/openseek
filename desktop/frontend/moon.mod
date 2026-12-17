name = "openseek_desktop/frontend"

version = "0.1.5"

import {
  "moonbitlang/moon_workspace@0.1.0",
  "moonbitlang/github_workspace@0.1.3",
  "moonbitlang/openseek_protocol@0.7.0",
  "moonbit-community/cmark@0.4.20",
  "moonbit-community/fuzzy_match@0.2.6",
  "moonbit-community/rabbita@0.18.0",
  "moonbit-community/rui@0.5.4",
  "moonbit-community/office-viewer@0.3.3",
  "moonbitlang/editor@0.4.6",
  "moonbitlang/x@0.5.10",
  "moonbitlang/openseek@0.9.3",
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
