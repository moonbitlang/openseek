///|
pub fn render_diago_diagram_svg(source : String) -> String? {
  @diagrams_svg.render_diago(source)
}

///|
pub fn render_uml_diagram_svg(source : String) -> String? {
  @diagrams_svg.render_uml(source)
}

///|
pub fn render_mbti_diagram_svg(source : String) -> String? {
  @diagrams_svg.render_mbti(source)
}

///|
pub fn render_package_dep_diagram_svg(source : String) -> String? {
  @diagrams_svg.render_package_deps(source)
}
