// Shared branch and pull-request presentation. Owners translate their host or
// app-server replies into these opaque values; this package alone decides the
// chip label, CI tone, tooltip, popover rows, and external links.

///|
#derive(Eq)
struct GitChecks {
  passed : Int32
  failed : Int32
  pending : Int32
}

///|
pub fn GitChecks::GitChecks(
  passed~ : Int32,
  failed~ : Int32,
  pending~ : Int32,
) -> GitChecks {
  { passed, failed, pending, }
}

///|
#derive(Eq)
struct GitPullRequest {
  number : Int32
  title : String
  state : String
  draft : Bool
  url : String
  checks : GitChecks?
}

///|
pub fn GitPullRequest::GitPullRequest(
  number~ : Int32,
  title~ : String,
  state~ : String,
  draft~ : Bool,
  url~ : String,
  checks? : GitChecks,
) -> GitPullRequest {
  { number, title, state, draft, url, checks, }
}

///|
#derive(Eq)
struct GitChanges {
  added : Int32
  removed : Int32
  files : Int32
  partial : Bool
  base : String?
}

///|
pub fn GitChanges::GitChanges(
  added~ : Int32,
  removed~ : Int32,
  files~ : Int32,
  partial~ : Bool,
  base? : String,
) -> GitChanges {
  { added, removed, files, partial, base, }
}

///|
fn GitChanges::file_count(
  locale~ : @i18n.Locale = English,
  self : GitChanges,
) -> String {
  if self.files == 1 {
    ui(locale, OneFile)
  } else {
    dynamic_text(locale, DFileCount(self.files.to_string()))
  }
}

///|
#derive(Eq)
struct GitPresentation {
  branch : String
  changes : GitChanges?
  pull_request : GitPullRequest?
  compare_url : String?
  missing_pull_request : String?
  allow_links : Bool
}

///|
pub fn GitPresentation::GitPresentation(
  branch~ : String,
  changes? : GitChanges,
  pull_request? : GitPullRequest,
  compare_url? : String,
  missing_pull_request? : String,
  allow_links~ : Bool = true,
) -> GitPresentation {
  {
    branch,
    changes,
    pull_request,
    compare_url,
    missing_pull_request,
    allow_links,
  }
}

///|
fn GitPresentation::label(self : GitPresentation) -> String {
  self.pull_request
  .map(pull_request => pull_request.label())
  .unwrap_or(self.branch)
}

///|
fn GitPresentation::summary(
  locale~ : @i18n.Locale,
  self : GitPresentation,
) -> String {
  if self.pull_request is Some(pull_request) {
    pull_request.checks
    .map(checks => "\{pull_request.title} — CI \{checks.summary(locale~)}")
    .unwrap_or(pull_request.title)
  } else {
    dynamic_text(locale, DOnBranch(self.branch.to_string()))
  }
}

///|
/// Render the complete Git affordance. Conditional popover content is appended
/// after the stable button so opening it never replaces the node under the
/// pointer in Rabbita's positional renderer.
fn GitPresentation::render(
  locale~ : @i18n.Locale = English,
  self : GitPresentation,
  open~ : Bool,
  toggle~ : @cmd.Cmd,
) -> @html.Html {
  ignore(locale)
  let glyph = if self.pull_request is Some(_) {
    @icons.icon_pull_request
  } else {
    @icons.icon_git_branch
  }
  let children : Array[@html.Html] = [
    @ui.ghost_control(
      open~,
      class="composer-git-button \{self.tone()}",
      title=self.summary(locale~),
      on_click=toggle,
      [
        @html.span(class="composer-git-glyph", @icons.icon(glyph)),
        @html.span(class="composer-git-label", self.label()),
      ],
    ),
  ]
  if open {
    children.push(self.render_details(locale~))
  }
  @html.div(class="composer-git", children)
}

///|
fn GitPresentation::render_details(
  locale~ : @i18n.Locale = English,
  self : GitPresentation,
) -> @html.Html {
  ignore(locale)
  let rows : Array[@html.Html] = [
    GitPopoverRow::{
      key: ui(locale, BranchLabel),
      value: @html.span(class="composer-git-value", self.branch),
      note: self.changes.bind(changes => {
        changes.base.map(base => {
          dynamic_text(locale, DFromBranch(base.to_string()))
        })
      }),
    }.render(locale~),
  ]
  if self.changes is Some(changes) {
    rows.push(changes.render(locale~))
  }
  if self.pull_request is Some(pull_request) {
    rows.push(@html.div(class="composer-git-rule", @html.nothing))
    if self.allow_links {
      rows.push(
        GitPopoverLink::{
          label: pull_request.label(),
          note: Some(pull_request.title),
          href: pull_request.url,
          tone: "none",
          glyph: @icons.icon(@icons.icon_pull_request),
        }.render(locale~),
      )
      if pull_request.checks is Some(checks) {
        rows.push(
          GitPopoverLink::{
            label: "CI",
            note: Some(checks.summary(locale~)),
            href: "\{pull_request.url}/checks",
            tone: checks.tone(),
            glyph: @icons.icon(@icons.icon_tasklist),
          }.render(locale~),
        )
      }
    } else {
      rows.push(
        GitPopoverRow::{
          key: "PR",
          value: @html.span(class="composer-git-value", pull_request.label()),
          note: Some(pull_request.title),
        }.render(locale~),
      )
      if pull_request.checks is Some(checks) {
        rows.push(
          GitPopoverRow::{
            key: "CI",
            value: @html.span(
              class="composer-git-value",
              checks.summary(locale~),
            ),
            note: None,
          }.render(locale~),
        )
      }
    }
  } else if self.allow_links && self.compare_url is Some(url) {
    rows.push(@html.div(class="composer-git-rule", @html.nothing))
    rows.push(
      GitPopoverLink::{
        label: ui(locale, CreatePullRequest),
        note: None,
        href: url,
        tone: "none",
        glyph: @icons.icon(@icons.icon_pull_request),
      }.render(locale~),
    )
  } else if self.missing_pull_request is Some(label) {
    rows.push(
      GitPopoverRow::{
        key: "PR",
        value: @html.span(class="composer-git-value", label),
        note: None,
      }.render(locale~),
    )
  }
  @ui.menu_surface(class="composer-git-menu", rows)
}

///|
fn GitChanges::render(
  locale~ : @i18n.Locale = English,
  self : GitChanges,
) -> @html.Html {
  ignore(locale)
  let value = if self.files > 0 {
    @html.span(class="composer-git-diff", [
      @html.span(class="composer-diff-added", "+\{self.added}"),
      @html.span(class="composer-diff-removed", "−\{self.removed}"),
    ])
  } else if self.partial {
    @html.span(class="composer-git-clean", ui(locale, NotCounted))
  } else {
    @html.span(class="composer-git-clean", ui(locale, NoChanges))
  }
  let note = self.note(locale)
  GitPopoverRow::{ key: ui(locale, ChangesLabel), value, note, }.render(locale~)
}

///|
fn GitChanges::note(self : GitChanges, locale : @i18n.Locale) -> String? {
  let counted = if self.files == 0 {
    None
  } else {
    Some(self.file_count(locale~))
  }
  let note = if !self.partial {
    counted
  } else if counted is Some(counted) {
    Some(
      match locale {
        SimplifiedChinese => "\{counted}，其余未跟踪文件未计入"
        TraditionalChinese => "\{counted}，其餘未追蹤檔案未計入"
        Japanese => "\{counted}、残りの未追跡ファイルは未集計"
        English => "\{counted}, untracked tail uncounted"
        Spanish =>
          "\{counted}, sin contar los archivos restantes sin seguimiento"
      },
    )
  } else {
    Some(
      match locale {
        SimplifiedChinese => "其余未跟踪文件未计入"
        TraditionalChinese => "其餘未追蹤檔案未計入"
        Japanese => "残りの未追跡ファイルは未集計"
        English => "untracked tail uncounted"
        Spanish => "archivos restantes sin seguimiento no contados"
      },
    )
  }
  note
}

///|
priv struct GitPopoverRow {
  key : String
  value : @html.Html
  note : String?
}

///|
fn GitPopoverRow::render(
  locale~ : @i18n.Locale = English,
  self : GitPopoverRow,
) -> @html.Html {
  ignore(locale)
  let children : Array[@html.Html] = [
    @html.span(class="composer-git-key", self.key),
    self.value,
  ]
  if self.note is Some(note) {
    children.push(@html.span(class="composer-git-note", note))
  }
  @html.div(class="composer-git-row", children)
}

///|
priv struct GitPopoverLink {
  label : String
  note : String?
  href : String
  tone : String
  glyph : @html.Html
}

///|
fn GitPopoverLink::render(
  locale~ : @i18n.Locale = English,
  self : GitPopoverLink,
) -> @html.Html {
  let children : Array[@html.Html] = [
    @html.span(class="composer-git-glyph \{self.tone}", self.glyph),
    @html.span(class="composer-git-value", self.label),
  ]
  if self.note is Some(note) {
    children.push(@html.span(class="composer-git-note", note))
  }
  let external_label = ui(locale, OpenExternalBrowser)
  @html.div(class="composer-git-link-row", [
    @html.a(
      class="composer-git-link",
      href=self.href,
      target=Blank,
      rel="noopener noreferrer",
      children,
    ),
    @html.a(
      class="composer-git-out",
      href=self.href,
      target=Blank,
      rel="noopener noreferrer",
      escape=true,
      title=external_label,
      attrs=@html.Attrs::build().aria_label(external_label),
      @icons.icon(@icons.icon_link_external),
    ),
  ])
}
