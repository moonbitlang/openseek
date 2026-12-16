name = "openseek_desktop"

version = "0.1.5"

import {
  "moonbitlang/moon_workspace@0.1.0",
  "moonbitlang/github_workspace@0.1.3",
  "moonbitlang/openseek_connectors@0.1.0",
  "moonbitlang/moonbit365_schedules@0.1.0",
  "moonbitlang/openseek_protocol@0.7.0",
  "moonbit-community/fuzzy_match@0.2.6",
  "moonbit-community/proton_contract@0.11.4",
}

readme = "README.md"

license = "Apache-2.0"

description = "Shared desktop contracts, policies, and packaging tools for SeekMoon."

warnings = "+implicit_impl_as_method+test_unqualified_package"

preferred_target = "native"

supported_targets = "native+js+wasm"
