///|
pub using @shared {type Service}

///|
pub fn create(bundled : @pathx.Path?) -> Service {
  @shared.Service(
    bundled.map(path => path.to_string()),
    overrides=@skill_library.global_library_dir,
    begin_browser~,
  )
}
