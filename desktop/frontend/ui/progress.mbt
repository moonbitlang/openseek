///|
pub fn progress_track(class~ : String, fills : Array[@html.Html]) -> @html.Html {
  @html.div(class="progress-track \{class}", fills)
}

///|
pub fn progress_fill(
  class~ : String,
  percent_tenths? : Int,
) -> @html.Html {
  let style = match percent_tenths {
    Some(n) => ["--progress-width: \{n / 10}.\{n % 10}%"]
    None => []
  }
  @html.div(class="progress-fill \{class}", style~, "")
}
