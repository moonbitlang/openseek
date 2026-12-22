///|
priv struct MetricsCache {
  mut epoch : Int32
  entries : Map[(String, String, String), @js_canvas.TextMetrics]
}

///|
let metrics_cache : MetricsCache = { epoch: -1, entries: Map([]), }

///|
/// Measures one text run on the shared Canvas 2D context, caching per font
/// epoch so Diago, UML, and Graphviz share measurements and invalidate
/// automatically when `document.fonts` finishes loading.
fn measure_text_cached(
  font~ : String,
  text~ : String,
  stretch~ : String = "normal",
) -> @js_canvas.TextMetrics {
  let epoch = @js_canvas.font_epoch()
  if metrics_cache.epoch != epoch {
    metrics_cache.entries.clear()
    metrics_cache.epoch = epoch
  }
  let key = (font, stretch, text)
  if metrics_cache.entries.get(key) is Some(cached) {
    return cached
  }
  let measured = @js_canvas.measure_text(font~, text~, stretch~)
  if metrics_cache.entries.length() >= 4096 {
    metrics_cache.entries.clear()
  }
  metrics_cache.entries[key] = measured
  measured
}

///|
fn split_font_families(css_list : String) -> Array[String] {
  let families : Array[String] = []
  let mut current = StringBuilder()
  let mut quote : Char? = None
  let mut escaped = false
  for ch in css_list {
    if escaped {
      current.write_char(ch)
      escaped = false
      continue
    }
    if ch == '\\' && quote is Some(_) {
      escaped = true
      continue
    }
    match quote {
      Some(active_quote) =>
        if ch == active_quote {
          quote = None
        } else {
          current.write_char(ch)
        }
      None =>
        if ch == '"' || ch == '\'' {
          quote = Some(ch)
        } else if ch == ',' {
          let name = current.to_string().trim().to_owned()
          if !name.is_empty() {
            families.push(name)
          }
          current = StringBuilder()
        } else {
          current.write_char(ch)
        }
    }
  }
  let last = current.to_string().trim().to_owned()
  if !last.is_empty() {
    families.push(last)
  }
  families
}

///|
fn css_string_content(value : String) -> String {
  let output = StringBuilder()
  for char in value {
    match char {
      '\\' => output.write_string("\\\\")
      '"' => output.write_string("\\\"")
      '\n' => output.write_string("\\a ")
      '\r' => output.write_string("\\d ")
      '\u000C' => output.write_string("\\c ")
      '\u0000' => output.write_char('\uFFFD')
      _ if char < ' ' || char == '<' || char == '>' || char == '&' =>
        output.write_string("\\\{char.to_int().to_string(radix=16)} ")
      _ => output.write_char(char)
    }
  }
  output.to_string()
}

///|
fn css_family_list(names : Array[String]) -> String {
  names
  .map(name => {
    match name.to_lower() {
      "serif"
      | "sans-serif"
      | "monospace"
      | "cursive"
      | "fantasy"
      | "system-ui"
      | "ui-serif"
      | "ui-sans-serif"
      | "ui-monospace"
      | "ui-rounded"
      | "math"
      | "emoji"
      | "fangsong" => name
      _ => "\"\{css_string_content(name)}\""
    }
  })
  .join(", ")
}

///|
fn diago_font_shorthand(
  face : @diago_fonts.Face,
  size : Int32,
  family : String,
) -> String {
  let style = match face {
    SansRegular | MonoRegular => ""
    SansBold | MonoBold => "bold "
    SansSemibold => "600 "
    SansItalic | MonoItalic => "italic "
  }
  "\{style}\{size}px \{family}"
}

///|
fn measure_diago_text(
  font : String,
  text : String,
  size : Int32,
  bounds_with_dot : Bool,
  code_line_height : Bool,
) -> @diago_fonts.Measurement {
  let lines = text.split("\n").to_array()
  let mut width = 0.0
  let mut first_content : Int32 = -1
  let mut last_content : Int32 = -1
  for index, line_view in lines {
    if !line_view.trim().is_empty() {
      if first_content < 0 {
        first_content = index
      }
      last_content = index
    }
    let run = if code_line_height {
      line_view
      .to_owned()
      .replace_all(old=" ", new="\u00a0")
      .replace_all(old="\t", new="\u00a0\u00a0\u00a0\u00a0")
    } else {
      line_view.to_owned()
    }
    let metrics = measure_text_cached(font~, text=run)
    let left = -metrics.actual_left
    let right = metrics.actual_right
    let line_width = if bounds_with_dot {
      @cmp.maximum(right, metrics.width) - @cmp.minimum(left, 0.0)
    } else {
      right - left
    }
    width = @cmp.maximum(width, line_width)
  }
  let font_bounds = measure_text_cached(font~, text="")
  let font_height = font_bounds.font_ascent + font_bounds.font_descent
  let size_px = size.to_double()
  let height = if code_line_height {
    let leading = if first_content > 0 { size_px } else { 0.0 }
    let trailing = (lines.length() - 1 - last_content).to_double()
    font_height +
    leading +
    ((lines.length() - 1).to_double() + trailing) * size_px * 1.3
  } else if first_content < 0 {
    0.0
  } else {
    font_height + (last_content - first_content).to_double() * size_px
  }
  { width, height, }
}

///|
fn compile_diago(source : String) -> String? {
  guard @js_canvas.is_available() else { return None }
  let sans_raw = @js_canvas.document_font_stack(
    property="--font-family-sans",
    fallback="system-ui, sans-serif",
  )
  let mono_raw = @js_canvas.document_font_stack(
    property="--font-family-mono",
    fallback="monospace",
  )
  guard !sans_raw.is_empty() && !mono_raw.is_empty() else { return None }
  let sans = split_font_families(sans_raw)
  let mono = split_font_families(mono_raw)
  guard !sans.is_empty() && !mono.is_empty() else { return None }
  let sans_css = css_family_list(sans)
  let mono_css = css_family_list(mono)
  let measurer = @diago_fonts.Measurer::new(request => {
    let family = match request.face {
      SansRegular | SansBold | SansSemibold | SansItalic => sans_css
      MonoRegular | MonoBold | MonoItalic => mono_css
    }
    let font = diago_font_shorthand(request.face, request.font_size, family)
    measure_diago_text(
      font,
      request.text,
      request.font_size,
      request.bounds_with_dot,
      request.code_line_height,
    )
  })
  let fonts : @diago_fonts.Resolver = face => {
    match face {
      SansRegular | SansBold | SansSemibold | SansItalic =>
        Some(CssFamily(sans))
      MonoRegular | MonoBold | MonoItalic => Some(CssFamily(mono))
    }
  }
  Some(@diago_svg.compile_svg(source, fonts~, measurer=Some(measurer))) catch {
    _ => None
  }
}

///|
priv struct UmlRawMetrics {
  advance : Double
  left : Double
  right : Double
  ascent : Double
  descent : Double
}

///|
fn measure_uml_raw(
  font : String,
  text : String,
  tab_size : Int32,
) -> UmlRawMetrics {
  let bounds = measure_text_cached(font~, text="Mg")
  let mut max_advance = 0.0
  let mut max_left = 0.0
  let mut max_right = 0.0
  let mut ascent = bounds.font_ascent
  let mut descent = bounds.font_descent
  let mut tab_width : Double? = None
  for line_view in text.split("\n") {
    let mut advance = 0.0
    let mut left = 0.0
    let mut right = 0.0
    let parts = line_view.split("\t").to_array()
    for index, part_view in parts {
      let measured = measure_text_cached(font~, text=part_view.to_owned())
      left = @cmp.minimum(left, advance - measured.actual_left)
      right = @cmp.maximum(right, advance + measured.actual_right)
      advance += measured.width
      ascent = @cmp.maximum(ascent, measured.font_ascent)
      descent = @cmp.maximum(descent, measured.font_descent)
      if index < parts.length() - 1 {
        let resolved_tab = match tab_width {
          Some(width) => width
          None => {
            let width = measure_text_cached(font~, text=" ").width *
              tab_size.to_double()
            tab_width = Some(width)
            width
          }
        }
        if resolved_tab > 0.0 {
          advance = ((advance / resolved_tab).floor() + 1.0) * resolved_tab
        }
      }
    }
    max_advance = @cmp.maximum(max_advance, advance)
    max_left = @cmp.maximum(max_left, -left)
    max_right = @cmp.maximum(max_right, right - advance)
  }
  { advance: max_advance, left: max_left, right: max_right, ascent, descent, }
}

///|
let uml_measurer : @uml_metrics.Measurer = @uml_metrics.Measurer::new((
  font,
  text,
) => {
  let style = match font.style {
    Normal => "normal"
    Italic => "italic"
  }
  let css = "\{style} \{font.font_weight} \{font.font_size}px \{font.font_family}"
  let measured = measure_uml_raw(css, text, font.tab_size)
  let bounds = measure_uml_raw(css, "", font.tab_size)
  {
    width: (measured.advance + measured.left + measured.right).ceil().to_int(),
    advance_width: measured.advance,
    height: text.split("\n").count() * font.line_height,
    ascent: measured.ascent.ceil().to_int(),
    descent: measured.descent.ceil().to_int(),
    baseline: bounds.ascent.ceil().to_int(),
    ink_left: measured.left,
    ink_right: measured.right,
  }
})

///|
priv struct GraphvizCanvas {}

///|
impl @graphviz_metrics.Measurer for GraphvizCanvas with fn measure(
  _self,
  font,
  text,
) {
  let resolved = @graphviz_metrics.resolve_font(font.name)
  let weight = match resolved.weight {
    Some("demi") => "600"
    Some("light") => "300"
    Some("medium") => "500"
    Some("book") | Some("roman") | None => "normal"
    Some(weight) => weight
  }
  let style = resolved.style.unwrap_or("normal")
  let size_px = font.size_pt * 96.0 / 72.0
  let css_font = "\{style} \{weight} \{size_px}px \{resolved.family}"
  let measured = measure_text_cached(
    font=css_font,
    text~,
    stretch=resolved.stretch.unwrap_or("normal"),
  )
  let px_to_pt = 72.0 / 96.0
  let ascent_pt = measured.font_ascent * px_to_pt
  let descent_pt = measured.font_descent * px_to_pt
  {
    width_pt: measured.width * px_to_pt,
    height_pt: ascent_pt + descent_pt,
    ascent_pt,
    descent_pt,
    ink: Some({
      left_pt: -measured.actual_left * px_to_pt,
      right_pt: measured.actual_right * px_to_pt,
      ascent_pt: measured.actual_ascent * px_to_pt,
      descent_pt: measured.actual_descent * px_to_pt,
    }),
  }
}

///|
fn render_with_graphviz(
  render : (@graphviz_text.Context) -> String raise,
) -> String? {
  guard @js_canvas.is_available() else { return None }
  let context = @graphviz_text.Context::new(GraphvizCanvas::{ })
  Some(render(context)) catch {
    _ => None
  }
}

///|
/// Keep every synchronous UML surface on the same CSS-backed palette as
/// `viewer/diagrams/svg/svg.mbt`.
fn viewer_uml_color_scheme() -> @uml_style.ColorScheme {
  let foreground = "var(--vscode-editor-foreground, #1f2328)"
  let muted = "var(--vscode-descriptionForeground, #6e7781)"
  let surface = "var(--vscode-editorWidget-background, var(--vscode-editor-background, #ffffff))"
  let note_surface = "var(--vscode-editorHoverWidget-background, var(--vscode-editorWidget-background, #fff8c5))"
  ColorScheme(
    foreground,
    foreground,
    canvas="none",
    node=surface,
    note=note_surface,
    partition="none",
    participant=surface,
    activation=surface,
    lifeline=muted,
    divider=muted,
    divider_title=surface,
    delay=muted,
    reference_tab=surface,
    page_break=muted,
    transparent="none",
  )
}

///|
#export_name("render_diago")
pub fn render_diago(source : String) -> @js_nullable_string.NullableString {
  @js_nullable_string.NullableString::from_option(compile_diago(source))
}

///|
#export_name("render_uml")
pub fn render_uml(source : String) -> @js_nullable_string.NullableString {
  @js_nullable_string.NullableString::from_option(
    render_with_graphviz(graphviz_context => {
      @uml.render_svg(
        source,
        color_scheme=viewer_uml_color_scheme(),
        measurer=uml_measurer,
        graphviz_context~,
      )
    }),
  )
}

///|
#export_name("render_mbti")
pub fn render_mbti(source : String) -> @js_nullable_string.NullableString {
  @js_nullable_string.NullableString::from_option(
    render_with_graphviz(graphviz_context => {
      @uml.render_mbti_svg(
        source,
        color_scheme=viewer_uml_color_scheme(),
        measurer=uml_measurer,
        graphviz_context~,
      )
    }),
  )
}

///|
#export_name("render_package_deps")
pub fn render_package_deps(
  source : String,
) -> @js_nullable_string.NullableString {
  @js_nullable_string.NullableString::from_option(
    render_with_graphviz(graphviz_context => {
      @uml.render_package_dep_svg(
        source,
        color_scheme=viewer_uml_color_scheme(),
        graphviz_context~,
      )
    }),
  )
}
