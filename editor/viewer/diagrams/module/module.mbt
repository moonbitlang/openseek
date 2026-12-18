///|
#export_name("render_diago")
pub fn render_diago(source : String) -> @js.Nullable[String] {
  @js.Nullable::from_option(@svg.render_diago(source))
}

///|
#export_name("render_uml")
pub fn render_uml(source : String) -> @js.Nullable[String] {
  @js.Nullable::from_option(@svg.render_uml(source))
}

///|
#export_name("render_mbti")
pub fn render_mbti(source : String) -> @js.Nullable[String] {
  @js.Nullable::from_option(@svg.render_mbti(source))
}

///|
#export_name("render_package_deps")
pub fn render_package_deps(source : String) -> @js.Nullable[String] {
  @js.Nullable::from_option(@svg.render_package_deps(source))
}
