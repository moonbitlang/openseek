///|
priv struct AppearanceGroup {
  title : String
  rows : Array[AppearanceRow]
}

///|
priv struct AppearanceRow {
  id : String
  label : String
  detail : String
  options : Array[@select.SettingOption]
  selected : String
  change : (String) -> Msg
}

///|
fn font_size_row(
  locale : @i18n.Locale,
  selected : AppFontSize,
) -> AppearanceRow {
  {
    id: "fontSize",
    label: @settings.text(locale, FontSize),
    detail: @settings.text(locale, FontSizeDescription),
    options: [
      for size in AppFontSizeMinPixels..<=AppFontSizeMaxPixels => {
        { value: size.to_string(), label: "\{size}px", }
      }
    ],
    selected: selected.wire(),
    change: value => FontSizeChanged(value),
  }
}

///|
fn appearance_groups(
  locale : @i18n.Locale,
  display : DisplayPreferences,
  show_sidebar_layout~ : Bool,
) -> Array[AppearanceGroup] {
  fn text(key : @settings.Message) -> String {
    @settings.text(locale, key)
  }
  let theme : AppearanceRow = {
    id: "theme",
    label: text(Theme),
    detail: text(ThemeDescription),
    options: [
      { value: "system", label: text(System), },
      { value: "light", label: text(Light), },
      { value: "dark", label: text(Dark), },
    ],
    selected: display.theme.wire(),
    change: value => ThemeChanged(value),
  }
  let font = font_size_row(
    locale,
    display.app_font_size.unwrap_or_else(AppFontSize::current),
  )
  let workspace : Array[AppearanceRow] = []
  if show_sidebar_layout {
    workspace.push({
      id: "sidebarLayout",
      label: text(SidebarLayout),
      detail: text(SidebarLayoutDescription),
      options: [
        {
          value: WorkSidebarLayout::BrowseByProject.wire(),
          label: text(ProjectOverview),
        },
        {
          value: WorkSidebarLayout::RecentConversations.wire(),
          label: text(ProjectFocus),
        },
      ],
      selected: display.work_sidebar_layout.wire(),
      change: value => WorkSidebarLayoutChanged(value),
    })
  }
  workspace.push({
    id: "fileTreeLayout",
    label: text(FileTreeLayout),
    detail: text(FileTreeDescription),
    options: [
      { value: "right-sidebar", label: text(RightSidebar), },
      { value: "bottom-panel", label: text(BottomPanel), },
    ],
    selected: display.tree_layout.wire(),
    change: value => TreeLayoutChanged(value),
  })
  workspace.push({
    id: "transcriptView",
    label: text(TranscriptView),
    detail: text(TranscriptViewDescription),
    options: [
      { value: "minimal", label: text(MinimalView), },
      { value: "detail", label: text(DetailView), },
    ],
    selected: if display.minimal_transcript {
      "minimal"
    } else {
      "detail"
    },
    change: value => MinimalTranscriptChanged(value == "minimal"),
  })
  [
    { title: text(ThemeTypography), rows: [theme, font], },
    { title: text(WorkspaceLayout), rows: workspace, },
  ]
}

///|
fn AppearanceRow::view(
  self : AppearanceRow,
  dispatch : @cmd.Emit[Msg],
  font_size_select : @html.Html,
) -> @html.Html {
  let control = if self.id == "fontSize" {
    font_size_select
  } else {
    @ui.settings_segmented(
      label=self.label,
      self.options.map(option => {
        label: option.label,
        active: self.selected == option.value,
        on_click: dispatch((self.change)(option.value)),
      }),
    )
  }
  @ui.form_row(self.label, [control], desc=self.detail)
}
