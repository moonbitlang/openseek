///|
fn office_zoom_bounds(pdf : Bool) -> (Int32, Int32) {
  if pdf {
    (25, 400)
  } else {
    (10, 200)
  }
}

///|
fn text_zoom_bounds(image : Bool) -> (Int32, Int32) {
  if image {
    (50, 300)
  } else {
    (50, 200)
  }
}

///|
fn State::effective_diff_layout(self : State, ctx : Ctx) -> ReviewDiffLayout {
  if ctx.narrow {
    self.mobile_diff_layout.unwrap_or(ReviewInline)
  } else {
    self.review_diff_layout
  }
}

///|
fn markdown_headings(content : String) -> Array[(Int32, String, Int32)] {
  let out : Array[(Int32, String, Int32)] = []
  let mut in_fence = false
  let mut fence_marker : UInt16 = 0
  let mut line_number = 0
  for raw in content.split("\n") {
    line_number += 1
    let trimmed = raw.trim_start()
    if trimmed.has_prefix("```") || trimmed.has_prefix("~~~") {
      let marker = trimmed[0]
      if !in_fence {
        in_fence = true
        fence_marker = marker
      } else if marker == fence_marker {
        in_fence = false
      }
      continue
    }
    if in_fence || !trimmed.has_prefix("#") {
      continue
    }
    let mut level = 0
    while level < trimmed.length() && trimmed[level] == '#' {
      level += 1
    }
    if level >= 1 &&
      level <= 6 &&
      level < trimmed.length() &&
      (trimmed[level] == ' ' || trimmed[level] == '\t') {
      let text = trimmed[level:].trim().to_owned()
      if !text.is_empty() {
        out.push((level, text, line_number))
      }
    }
  }
  out
}

///|
fn text_search_matches(
  content : String,
  query : String,
) -> Array[@common.Range] {
  let needle = query.to_lower()
  let matches : Array[@common.Range] = []
  guard !needle.is_empty() else { return matches }
  let needle_len = needle.length()
  let mut line_number = 0
  for raw_line in content.split("\n") {
    line_number += 1
    if raw_line.length() < needle_len {
      continue
    }
    let hay = raw_line.to_lower()
    let mut offset = 0
    while offset + needle_len <= hay.length() {
      match hay[offset:].find(needle) {
        Some(rel) => {
          let start = offset + rel
          let finish = start + needle_len
          matches.push(
            @common.Range(line_number, start + 1, line_number, finish + 1),
          )
          if matches.length() >= 1000 {
            return matches
          }
          offset = finish
        }
        None => break
      }
    }
  }
  matches
}

///|
fn State::active_searchable_text(self : State, ctx : Ctx) -> String? {
  if ctx.active_history_diff is Some(diff) {
    guard self.history_docs.get(history_diff_key(diff)) is Some(history) else {
      return None
    }
    match (history.original.text(), history.modified.text()) {
      (_, Some(modified)) if !modified.is_empty() => Some(modified)
      (Some(original), Some(_)) => Some(original)
      _ => None
    }
  } else {
    guard ctx.active_file is Some(path) && self.docs.get(path) is Some(doc) else {
      return None
    }
    if doc.review is Some({ view_mode: ReviewDiff, .. }) {
      return match doc.diff_content() {
        Some((original, modified)) =>
          Some(if !modified.is_empty() { modified } else { original })
        None => None
      }
    }
    match doc.state {
      TabLoaded(content~, ..) if !uses_mbti_diagram_surface(self, ctx) &&
        !uses_package_diagram_surface(self, ctx) => Some(content)
      _ => None
    }
  }
}

///|
fn State::text_matches_display(
  self : State,
  content : String,
) -> (String, Bool) {
  if self.text_query.is_blank() {
    return ("", false)
  }
  let matches = text_search_matches(content, self.text_query)
  let total = matches.length()
  if total == 0 {
    ("0 / 0", false)
  } else {
    let current = (self.text_search_index % total + total) % total + 1
    ("\{current} / \{total}", true)
  }
}

///|
fn State::office_paging(self : State, path : @common.Uri) -> (Int32, Int32)? {
  match self.docs.get(path) {
    Some({ state: TabOffice(document~, ..), .. }) if document.kind == PowerPoint &&
      document.item_count > 1 =>
      Some(
        (
          self.office_slides
          .get(path)
          .unwrap_or(1)
          .clamp(min=1, max=document.item_count),
          document.item_count,
        ),
      )
    Some({ state: TabPdf(document~, ..), .. }) =>
      document.pages.bind(total => {
        if total > 1 {
          Some((document.page, total))
        } else {
          None
        }
      })
    _ => None
  }
}

///|
fn State::office_matches(
  self : State,
  locale : @i18n.Locale,
  pdf : (@common.Uri, PdfDocument, String)?,
) -> (String, Bool) {
  if self.office_query.is_blank() {
    return ("", false)
  }
  let (current, total, ready) = match pdf {
    Some((path, document, _)) => {
      guard document.search is Some(result) else {
        return (ui(locale, PdfSearching), false)
      }
      (
        result.0,
        result.1,
        document.status == PdfReady && !self.docs[path].stale,
      )
    }
    None => {
      let (current, total) = self.office_search_match.unwrap_or((0, 0))
      (current, total, true)
    }
  }
  ("\{current} / \{total}", ready && total > 0)
}

///|
/// Whether the active preview owns a native document toolbar slot.
/// Keep the single-row native header mounted across all narrow file and diff
/// states — including an open file-tree drawer, password prompts, binary or
/// oversized notices, and read failures — so mobile never falls back to the
/// desktop tab strip or breadcrumb bar.
fn State::toolbar_document_active(self : State, ctx : Ctx) -> Bool {
  guard ctx.narrow || @mobile_shell.owns(DocumentToolbar) else { return false }
  if ctx.active_history_diff is Some(_) {
    return true
  }
  ctx.active_file is Some(path) && self.docs.get(path) is Some(_)
}

///|
fn loading_toolbar_fields(file : String, title : String) -> Map[String, Json] {
  {
    "file": Json::string(file),
    "title": Json::string(title),
    "loading": Json::boolean(true),
  }
}

///|
fn State::notice_document_toolbar(
  file_id~ : String,
  title~ : String,
  version~ : String,
) -> Map[String, Json] {
  {
    "file": Json::string(file_id),
    "version": Json::string(version),
    "title": Json::string(title),
    "warning": Json::null(),
    "paging": Json::null(),
    "search": Json::null(),
    "extra": Json::array([]),
  }
}

///|
fn State::text_zoom_toolbar_fields(
  self : State,
  locale : @i18n.Locale,
  form : @mobile_shell.Form[Msg],
  fields : Map[String, Json],
  image~ : Bool,
  fit_label? : String,
  fit_action~ : Msg,
  fit_active~ : Bool,
) -> Unit {
  let (minimum, maximum) = text_zoom_bounds(image)
  let step = if image { 25 } else { 10 }
  let zoom = self.text_zoom.clamp(min=minimum, max=maximum)
  fields["zoom"] = Json::number(zoom.to_double())
  fields["zoomOut"] = form.control(
    "zoomOut",
    ui(locale, OfficeZoomOut),
    TextZoomChanged((zoom - step).to_string()),
    enabled=zoom > minimum,
  )
  fields["zoomIn"] = form.control(
    "zoomIn",
    ui(locale, OfficeZoomIn),
    TextZoomChanged((zoom + step).to_string()),
    enabled=zoom < maximum,
  )
  fields["reset"] = form.control(
    "reset",
    ui(locale, OfficeZoomReset),
    TextZoomChanged("100"),
  )
  fields["fit"] = form.control(
    "fit",
    fit_label.unwrap_or(ui(locale, PdfFitWidth)),
    fit_action,
  )
  fields["fitWidth"] = Json::boolean(fit_active)
}

///|
fn State::text_search_toolbar_json(
  self : State,
  locale : @i18n.Locale,
  form : @mobile_shell.Form[Msg],
  content : String,
) -> Json {
  let (count, matches) = self.text_matches_display(content)
  form.register_edit("query", value => TextSearchChanged(value))
  {
    "id": "query",
    "label": ui(locale, OfficeFind),
    "value": self.text_query,
    "count": count,
    "previous": form.control(
      "previousMatch",
      ui(locale, PdfPreviousMatch),
      TextSearchStepped(true),
      enabled=matches,
    ),
    "next": form.control(
      "nextMatch",
      ui(locale, PdfNextMatch),
      TextSearchStepped(false),
      enabled=matches,
    ),
  }
}

///|
fn State::active_file_review_progress(self : State, ctx : Ctx) -> Bool? {
  guard ctx.active_file is Some(path) &&
    self.docs.get(path) is Some({ review: Some(review), .. }) &&
    self.changes is ChangeListReady(files~, ..) &&
    files.contains(review.selected) else {
    return None
  }
  Some(self.changed_file_review_state(review.selected) is ReviewComplete)
}

///|
fn State::diff_document_toolbar(
  self : State,
  ctx : Ctx,
  locale : @i18n.Locale,
  form : @mobile_shell.Form[Msg],
  file_id~ : String,
  title~ : String,
  version~ : String,
  original~ : String,
  modified~ : String,
  is_history~ : Bool,
  supports_moon~ : Bool,
) -> Map[String, Json] {
  let display = current_review_navigation_display(self, ctx)
  let paging : Json = if display.position is Some(position) &&
    position.total > 0 {
    form.register_edit("page", value => ReviewHunkJumped(value))
    {
      "id": "page",
      "label": ui(locale, ChangeNumber),
      "current": position.current,
      "total": position.total,
      "previous": form.control(
        "previous",
        ui(locale, PreviousChange),
        RevealPreviousReviewDiffChange,
        enabled=display.enabled,
      ),
      "next": form.control(
        "next",
        ui(locale, NextChange),
        RevealNextReviewDiffChange,
        enabled=display.enabled,
      ),
    }
  } else if display.file_position is Some((index, total)) && total > 1 {
    {
      "id": "page",
      "label": ui(locale, ChangedFiles),
      "current": index + 1,
      "total": total,
      "previous": form.control(
        "previous",
        ui(locale, PreviousChange),
        RevealPreviousReviewDiffChange,
        enabled=display.enabled,
      ),
      "next": form.control(
        "next",
        ui(locale, NextChange),
        RevealNextReviewDiffChange,
        enabled=display.enabled,
      ),
    }
  } else {
    Json::null()
  }
  let extra : Array[Json] = []
  if !is_history {
    extra.push(form.control("viewFile", ui(locale, ShowFile), ToggleReviewDiff))
  }
  let layout_label = match self.effective_diff_layout(ctx) {
    ReviewInline => ui(locale, SplitDiffLayout)
    ReviewSideBySide => ui(locale, UnifiedDiffLayout)
  }
  extra.push(form.control("diffLayout", layout_label, ToggleReviewDiffLayout))
  if supports_moon {
    for
      (id, mode) in [
        ("modeLine", ReviewDiffLine),
        ("modeToken", ReviewDiffToken),
        ("modeTree", ReviewDiffTree),
      ] {
      extra.push(
        form.control(
          id,
          mode.label(locale~),
          ReviewDiffModeSelected(mode),
          selected=self.review_diff_mode == mode,
        ),
      )
    }
    if self.review_diff_mode != ReviewDiffLine {
      extra.push(
        form.control(
          "ignoreComments",
          ui(locale, IgnoreComments),
          ToggleReviewDiffIgnoreComments,
          selected=self.review_diff_ignore_comments,
        ),
      )
      extra.push(
        form.control(
          "ignoreTests",
          ui(locale, IgnoreTests),
          ToggleReviewDiffIgnoreTests,
          selected=self.review_diff_ignore_tests,
        ),
      )
    }
  }
  if !is_history {
    if ctx.github.has_open_pr() {
      extra.push(
        form.control(
          "githubComments",
          @github_review.comments_label(locale),
          GithubReview(Toggle),
          selected=self.github_review.enabled,
        ),
      )
      if self.github_review.enabled {
        extra.push(
          form.control(
            "githubRefresh",
            @github_review.refresh_label(locale),
            GithubReview(Refresh),
            enabled=!self.github_review.loading && !self.github_review.busy,
          ),
        )
      }
    }
    if display.hunk_toggle is Some((hunk_state, disabled)) && !disabled {
      extra.push(
        form.control(
          "markHunk",
          ui(locale, MarkViewed),
          ToggleActiveReviewHunk,
          selected=hunk_state is ReviewHunkViewed,
        ),
      )
    }
    if self.active_file_review_progress(ctx) is Some(reviewed) {
      extra.push(
        form.control(
          "markFile",
          ui(locale, MarkFileReviewed),
          ToggleReviewProgress,
          selected=reviewed,
        ),
      )
    }
  }
  let searchable = if !modified.is_empty() { modified } else { original }
  let fields : Map[String, Json] = {
    "file": Json::string(file_id),
    "version": Json::string(version),
    "title": Json::string(title),
    "warning": Json::null(),
    "paging": paging,
    "search": self.text_search_toolbar_json(locale, form, searchable),
    "extra": Json::array(extra),
  }
  self.text_zoom_toolbar_fields(
    locale,
    form,
    fields,
    image=false,
    fit_label=ui(locale, WordWrap),
    fit_action=MobileSoftWrapToggled,
    fit_active=self.mobile_soft_wrap,
  )
  fields
}

///|
/// The shared viewer owns the bytes, selection, annotations and scroll state.
pub fn State::document_toolbar(
  self : State,
  ctx : Ctx,
  locale : @i18n.Locale,
  form : @mobile_shell.Form[Msg],
) -> Map[String, Json]? {
  guard self.toolbar_document_active(ctx) else { return None }
  if ctx.active_history_diff is Some(diff) {
    let key = history_diff_key(diff)
    let file_id = "git-history:\{key}"
    let title = "\{basename(diff.path)} (\{short_commit(diff.commit)})"
    guard self.history_docs.get(key) is Some(history) else {
      return Some(loading_toolbar_fields(file_id, title))
    }
    return match (history.original, history.modified) {
      (HistoryBlobLoading, _) | (_, HistoryBlobLoading) =>
        Some(loading_toolbar_fields(file_id, title))
      (HistoryBlobContent(a), HistoryBlobContent(b)) =>
        Some(
          self.diff_document_toolbar(
            ctx,
            locale,
            form,
            file_id~,
            title~,
            version="history:\{key}:\{history.generation}:\{self.effective_diff_layout(ctx) == ReviewInline}:\{self.review_diff_mode.attribute()}",
            original=a,
            modified=b,
            is_history=true,
            supports_moon=supports_moon_diff(diff.path.0),
          ),
        )
      (HistoryBlobMissing, HistoryBlobContent(b)) =>
        Some(
          self.diff_document_toolbar(
            ctx,
            locale,
            form,
            file_id~,
            title~,
            version="history:\{key}:\{history.generation}:\{self.effective_diff_layout(ctx) == ReviewInline}:\{self.review_diff_mode.attribute()}",
            original="",
            modified=b,
            is_history=true,
            supports_moon=supports_moon_diff(diff.path.0),
          ),
        )
      (HistoryBlobContent(a), HistoryBlobMissing) =>
        Some(
          self.diff_document_toolbar(
            ctx,
            locale,
            form,
            file_id~,
            title~,
            version="history:\{key}:\{history.generation}:\{self.effective_diff_layout(ctx) == ReviewInline}:\{self.review_diff_mode.attribute()}",
            original=a,
            modified="",
            is_history=true,
            supports_moon=supports_moon_diff(diff.path.0),
          ),
        )
      _ =>
        Some(
          State::notice_document_toolbar(
            file_id~,
            title~,
            version="history-notice:\{key}:\{history.generation}",
          ),
        )
    }
  }
  guard ctx.active_file is Some(path) && self.docs.get(path) is Some(doc) else {
    return None
  }
  if doc.review is Some(review) {
    if doc.diff_is_pending() {
      return Some(loading_toolbar_fields(path.to_string(), doc.name))
    }
    if review.view_mode is ReviewDiff {
      guard doc.diff_content() is Some((original, modified)) else {
        return Some(
          State::notice_document_toolbar(
            file_id=path.to_string(),
            title=doc.name,
            version="review-notice:\{review.generation}:\{review.working_generation}",
          ),
        )
      }
      return Some(
        self.diff_document_toolbar(
          ctx,
          locale,
          form,
          file_id=path.to_string(),
          title=doc.name,
          version="review:\{review.generation}:\{review.working_generation}:\{self.effective_diff_layout(ctx) == ReviewInline}:\{self.review_diff_mode.attribute()}",
          original~,
          modified~,
          is_history=false,
          supports_moon=supports_moon_diff(path.path),
        ),
      )
    }
  }
  match doc.state {
    TabLoading | TabPdf(document={ status: PdfLoading, .. }, ..) =>
      Some(loading_toolbar_fields(path.to_string(), doc.name))
    TabLoaded(content~, sig~) => {
      let is_markdown_rendered = uses_markdown_presentation(doc.name) &&
        !markdown_source_selected(self, path, doc)
      let is_diagram = uses_mbti_diagram_surface(self, ctx) ||
        uses_package_diagram_surface(self, ctx)
      let paging : Json = if is_markdown_rendered {
        let headings = markdown_headings(content)
        let total = headings.length()
        if total > 1 {
          let current = self.markdown_section.clamp(min=1, max=total)
          form.register_edit("page", value => MarkdownSectionChanged(value))
          {
            "id": "page",
            "label": ui(locale, MarkdownSectionNumber),
            "current": current,
            "total": total,
            "previous": form.control(
              "previous",
              ui(locale, PreviousSection),
              MarkdownSectionChanged((current - 1).to_string()),
              enabled=current > 1,
            ),
            "next": form.control(
              "next",
              ui(locale, NextSection),
              MarkdownSectionChanged((current + 1).to_string()),
              enabled=current < total,
            ),
          }
        } else {
          Json::null()
        }
      } else {
        Json::null()
      }
      let extra : Array[Json] = []
      if markdown_view_available(self, ctx) {
        let source = markdown_source_selected(self, path, doc)
        extra.push(
          form.control(
            "viewMode",
            ui(locale, if source { RenderedLabel } else { SourceLabel }),
            MarkdownViewModeSelected(
              if source {
                MarkdownRendered
              } else {
                MarkdownSource
              },
            ),
          ),
        )
      }
      if mbti_view_available(self, ctx) {
        let diagram = self.mbti_view_mode(path) == MbtiDiagram
        extra.push(
          form.control(
            "viewMode",
            ui(locale, if diagram { SourceLabel } else { DiagramLabel }),
            MbtiViewModeSelected(if diagram { MbtiSource } else { MbtiDiagram }),
          ),
        )
      }
      if moon_mod_view_available(self, ctx) {
        let graph = self.moon_mod_view_mode(path) == MoonModDependencies
        extra.push(
          form.control(
            "viewMode",
            ui(locale, if graph { SourceLabel } else { DependencyGraph }),
            MoonModViewModeSelected(
              if graph {
                MoonModSource
              } else {
                MoonModDependencies
              },
            ),
          ),
        )
      }
      if doc.review is Some(_) && doc.diff_content() is Some(_) {
        extra.push(
          form.control("viewDiff", ui(locale, ViewFullDiff), ToggleReviewDiff),
        )
      }
      if self.active_file_review_progress(ctx) is Some(reviewed) {
        extra.push(
          form.control(
            "markFile",
            ui(locale, MarkFileReviewed),
            ToggleReviewProgress,
            selected=reviewed,
          ),
        )
      }
      let fields : Map[String, Json] = {
        "file": Json::string(path.to_string()),
        "version": Json::string(
          "text:\{sig}:\{is_markdown_rendered}:\{is_diagram}",
        ),
        "title": Json::string(doc.name),
        "warning": Json::null(),
        "paging": paging,
        "search": if is_diagram {
          Json::null()
        } else {
          self.text_search_toolbar_json(locale, form, content)
        },
        "extra": Json::array(extra),
      }
      if is_markdown_rendered || is_diagram {
        self.text_zoom_toolbar_fields(
          locale,
          form,
          fields,
          image=false,
          fit_action=TextZoomChanged("100"),
          fit_active=self.text_zoom == 100,
        )
      } else {
        self.text_zoom_toolbar_fields(
          locale,
          form,
          fields,
          image=false,
          fit_label=ui(locale, WordWrap),
          fit_action=MobileSoftWrapToggled,
          fit_active=self.mobile_soft_wrap,
        )
      }
      Some(fields)
    }
    TabImage(sig~, ..) => {
      let fields : Map[String, Json] = {
        "file": Json::string(path.to_string()),
        "version": Json::string("image:\{sig}"),
        "title": Json::string(doc.name),
        "warning": Json::null(),
        "paging": Json::null(),
        "search": Json::null(),
        "extra": Json::array([]),
      }
      self.text_zoom_toolbar_fields(
        locale,
        form,
        fields,
        image=true,
        fit_action=TextZoomChanged("100"),
        fit_active=self.text_zoom == 100,
      )
      Some(fields)
    }
    TabOffice(document~, sig~) =>
      self.office_or_pdf_document_toolbar(
        ctx,
        locale,
        form,
        path,
        doc,
        version=sig,
        warning=document.warning,
      )
    TabPdf(document~, sig~) if document.status is PdfReady && !doc.stale =>
      self.office_or_pdf_document_toolbar(
        ctx,
        locale,
        form,
        path,
        doc,
        version="\{sig}:\{document.generation}",
        warning="",
      )
    TabPdf(document~, sig~) =>
      Some(
        State::notice_document_toolbar(
          file_id=path.to_string(),
          title=doc.name,
          version="pdf-notice:\{sig}:\{document.generation}",
        ),
      )
    TabBinary =>
      Some(
        State::notice_document_toolbar(
          file_id=path.to_string(),
          title=doc.name,
          version="notice:binary:\{doc.name}",
        ),
      )
    TabOversized =>
      Some(
        State::notice_document_toolbar(
          file_id=path.to_string(),
          title=doc.name,
          version="notice:oversized:\{doc.name}",
        ),
      )
    TabDeleted =>
      Some(
        State::notice_document_toolbar(
          file_id=path.to_string(),
          title=doc.name,
          version="notice:deleted:\{doc.name}",
        ),
      )
    TabReadFailed(_) | TabUnavailable(_) =>
      Some(
        State::notice_document_toolbar(
          file_id=path.to_string(),
          title=doc.name,
          version="notice:failed:\{doc.name}",
        ),
      )
  }
}

///|
fn State::office_or_pdf_document_toolbar(
  self : State,
  ctx : Ctx,
  locale : @i18n.Locale,
  form : @mobile_shell.Form[Msg],
  path : @common.Uri,
  doc : Doc,
  version~ : String,
  warning~ : String,
) -> Map[String, Json]? {
  guard active_office_surface(self, ctx) is Some(config) &&
    config.kind is Some(kind) else {
    return Some(
      State::notice_document_toolbar(
        file_id=path.to_string(),
        title=doc.name,
        version="office-notice:\{version}",
      ),
    )
  }
  let pdf = active_pdf_document(self, ctx)
  let is_pdf = pdf is Some(_)
  let (minimum, maximum) = office_zoom_bounds(is_pdf)
  let zoom = config.zoom
  let (count, matches) = self.office_matches(locale, pdf)
  form.register_edit("query", value => OfficeSearchChanged(value))
  let paging : Json = if self.office_paging(path) is Some((page, total)) {
    let go = (value : String) => {
      if is_pdf {
        Msg::PdfPageChanged(value)
      } else {
        OfficeSlideChanged(value)
      }
    }
    form.register_edit("page", go)
    {
      "id": "page",
      "label": ui(
        locale,
        if is_pdf {
          PdfPageNumber
        } else {
          OfficeSlideNumber
        },
      ),
      "current": page,
      "total": total,
      "previous": form.control(
        "previous",
        ui(locale, if is_pdf { PdfPreviousPage } else { OfficePreviousSlide }),
        go((page - 1).to_string()),
        enabled=page > 1,
      ),
      "next": form.control(
        "next",
        ui(locale, if is_pdf { PdfNextPage } else { OfficeNextSlide }),
        go((page + 1).to_string()),
        enabled=page < total,
      ),
    }
  } else {
    Json::null()
  }
  let extra : Array[Json] = []
  if is_pdf {
    extra.push(form.control("rotate", ui(locale, PdfRotate), PdfRotated))
  } else if kind != PowerPoint {
    extra.push(
      form.control(
        "fonts",
        ui(
          locale,
          if self.office_prefer_system_fonts {
            OfficeBundledFonts
          } else {
            OfficeInstalledFonts
          },
        ),
        OfficeSystemFontsToggled,
      ),
    )
  }
  Some({
    "file": Json::string(path.to_string()),
    "version": Json::string(version),
    "title": Json::string(doc.name),
    "warning": if warning.is_empty() {
      Json::null()
    } else {
      Json::string(warning)
    },
    "paging": paging,
    "zoom": Json::number(zoom.to_double()),
    "zoomOut": form.control(
      "zoomOut",
      ui(locale, OfficeZoomOut),
      OfficeZoomChanged((zoom - 10).to_string()),
      enabled=zoom > minimum,
    ),
    "zoomIn": form.control(
      "zoomIn",
      ui(locale, OfficeZoomIn),
      OfficeZoomChanged((zoom + 10).to_string()),
      enabled=zoom < maximum,
    ),
    "reset": form.control(
      "reset",
      ui(locale, OfficeZoomReset),
      OfficeZoomChanged("100"),
    ),
    "fit": form.control(
      "fit",
      ui(locale, PdfFitWidth),
      if is_pdf {
        PdfFitWidth
      } else {
        OfficeFitWidth
      },
    ),
    "fitWidth": Json::boolean(
      office_zoom_preference(self, path, kind, narrow=ctx.narrow).fit_width,
    ),
    "search": {
      "id": "query",
      "label": ui(locale, OfficeFind),
      "value": self.office_query,
      "count": count,
      "previous": form.control(
        "previousMatch",
        ui(locale, PdfPreviousMatch),
        if is_pdf {
          PdfFind(true)
        } else {
          OfficeFind(true)
        },
        enabled=matches,
      ),
      "next": form.control(
        "nextMatch",
        ui(locale, PdfNextMatch),
        if is_pdf {
          PdfFind(false)
        } else {
          OfficeFind(false)
        },
        enabled=matches,
      ),
    },
    "extra": Json::array(extra),
  })
}
