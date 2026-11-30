///|
pub using @shared {type Service}

///|
pub fn create(bundled : @pathx.Path?) -> Service {
  @shared.Service(
    bundled.map(path => path.to_string()),
    overrides=() => @skills.global_library_dir().map(path => path.to_string()),
    begin_browser~,
  )
}
