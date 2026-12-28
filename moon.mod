name = "moonbitlang/openseek"

version = "0.9.6"

import {
  "moonbitlang/async@0.22.11",
  "bobzhang/open_in_browser@0.1.3",
  "moonbitlang/x@0.5.10",
  "moonbitlang/jsonl@0.2.1",
  "moonbitlang/openseek_protocol@0.7.0",
  "moonbit-community/rabbita@0.19.0",
  "moonbit-community/office-viewer@0.3.5",
  "moonbitlang/editor@0.5.0",
  "bobzhang/codemirror-lang@0.3.2",
  "moonbitlang/workflow@0.11.1",
  "Yoorkin/multipart@0.2.2",
  "moonbit-community/yaml@0.0.10",
  "moonbit-community/skills@0.2.0",
  "kokic/katex-parser@0.7.4",
  "bobzhang/images@0.1.1",
}

readme = "README.md"

repository = "https://github.com/moonbitlang/openseek"

license = "Apache-2.0"

keywords = [ ]

description = "DeepSeek-backed MoonBit coding agent"

preferred_target = "native"

warnings = "+missing_doc+unnecessary_view_op+test_unqualified_package+unused_default_value+implicit_impl_as_method+unused_optional_argument+unnecessary_annotation+result_error_return"

rule(
  name: "md_to_mbt_string",
  command: "moon run scripts/md_to_mbt_string -- \"$input\" \"$output\"",
)

rule(
  name: "mbtx_bundle",
  command: "moonx scripts/mbtx_bundle.mbtx \"$output\" $input",
)
