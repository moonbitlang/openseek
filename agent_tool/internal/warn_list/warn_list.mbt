///|
/// The `--warn-list` spec for standalone `.mbtx` scripts when warnings are
/// suppressed (`mbtx` default `warning: "off"` and `auto_check` on `.mbtx`
/// files). `-a` disables all warnings; each `+name@name` pair then re-enables a
/// selected correctness diagnostic and promotes it back to an error. Keep this
/// mnemonic list maintained by hand; `unused_mut` intentionally remains
/// suppressed for throwaway snippets.
pub const WarnOffList : String = "-a+partial_match@partial_match+multiline_string_escape@multiline_string_escape+invalid_inline_wasm@invalid_inline_wasm+unannotated_ffi@unannotated_ffi"
