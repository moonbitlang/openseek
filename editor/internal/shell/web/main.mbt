///|
fn main {
  @diagrams_svg.register_bundled()
  @diagrams.use_mermaid_module("/mermaid.wasm")
  @workbench.start_app()
}
