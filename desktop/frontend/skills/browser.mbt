///|
fn scroll_results_to_start() -> @cmd.Cmd {
  @cmd.custom_cmd(
    _ => {
      if @dom.document().get_element_by_id("skills-results").to_option()
        is Some(results) {
        results.set_scroll_top(0.0)
        if results.closest(".skills-page") is Some(page) {
          page.set_scroll_top(0.0)
        }
      }
    },
    kind=@cmd.after_render,
  )
}

///|
fn skill_card(
  locale : @i18n.Locale,
  state : State,
  library : Library,
  entry : SkillEntry,
  menus : Map[String, @html.Html],
  emit : @cmd.Emit[Msg],
) -> @html.Html {
  let (skill, open, menu) = match entry {
    Available(item) =>
      (item.for_display(), emit(PreviewMarket(item)), @html.nothing)
    InstalledEntry(item, ..) =>
      (
        item.skill,
        emit(PreviewInstalled(item)),
        menus.get(item.id).unwrap_or(@html.nothing),
      )
  }
  let title = skill.title()
  @html.div(class="skill-row", [
    @html.div(class="skill-header", [
      @html.button(
        class="skill-summary",
        attrs=@html.Attrs::build()
          .aria_label(title)
          .on_click(event => {
            // The native detail dialog restores this opener even on browsers that
            // do not focus buttons on pointer activation.
            if event.current_target().to_option() is Some(target) &&
              target.to_html_element() is Some(button) {
              button.focus()
            }
            open
          }),
        [@html.span(class="skill-name", title)],
      ),
      menu,
    ]),
    @html.div(class="skill-desc", skill.description),
    skill_footer(locale, state, library, entry, emit),
  ])
}

///|
fn StatusFilter::selector(
  self : StatusFilter,
  locale : @i18n.Locale,
) -> @select.Input[StatusFilter] {
  fn choice(
    value : StatusFilter,
    key : String,
    label : UiMessage,
  ) -> @select.Choice[StatusFilter] {
    { value, key, label: ui(locale, label), available: true, }
  }
  {
    label: ui(locale, Status),
    selected: self,
    choices: [
      choice(AllSkills, "all", AllStatuses),
      choice(EnabledSkills, "enabled", Enabled),
      choice(DisabledSkills, "disabled", Disabled),
      choice(WithUpdates, "updates", UpdateAvailable),
    ],
  }
}

///|
fn filter_select(
  locale : @rabbita.Val[@i18n.Locale],
  state : @rabbita.Val[State],
  emit : @cmd.Emit[Msg],
) -> @rabbita.Val[@html.Html] {
  @select.component(
    state.map2(locale, (state, locale) => {
      guard state.section is InstalledSkills else { return None }
      Some(state.filter.selector(locale))
    }),
    id="skills-status-filter",
    emit.map(value => FilterBy(value)),
  )
}

///|
#derive(Eq)
priv struct ToolbarTab {
  section : BrowseSection
  id : String
  label : String
  count : Int32?
  selected : Bool
}

///|
#derive(Eq)
priv struct Toolbar {
  tabs : Array[ToolbarTab]
  refresh : String
  can_refresh : Bool
}

///|
fn State::installed_count(state : State, input : Input) -> Int32? {
  let total = input.installed.length()
  if !input.available() ||
    state.installed_loading ||
    (total == 0 && state.notices.any(notice => notice is LibraryLoadFailed(_))) {
    None
  } else {
    Some(total)
  }
}

///|
fn State::toolbar(
  state : State,
  input : Input,
  locale : @i18n.Locale,
) -> Toolbar {
  let tabs : Array[ToolbarTab] = []
  for
    (section, id, label) in [
      (BrowseSection::Discover, "discover", DiscoverLabel),
      (InstalledSkills, "installed", InstalledLabel),
    ] {
    tabs.push({
      section,
      id,
      label: ui(locale, label),
      selected: section == state.section,
      count: if section is InstalledSkills {
        state.installed_count(input)
      } else {
        None
      },
    })
  }
  let loading = input.refreshing
  {
    tabs,
    refresh: ui(locale, if loading { Refreshing } else { Refresh }),
    can_refresh: !loading && input.available(),
  }
}

///|
fn Toolbar::tab_list(
  self : Toolbar,
  locale : @i18n.Locale,
  emit : @cmd.Emit[Msg],
) -> @html.Html {
  let tabs : Array[@html.Html] = []
  for { section, id, label, selected, count, } in self.tabs {
    tabs.push(
      @rui.tabs_trigger(
        value=id,
        id="skills-tab-" + id,
        controls="skills-results",
        selected~,
        on_value_change=@cmd.Emit(_ => emit(Browse(section))),
        class="skills-tab",
        style=[
          "flex:none;padding:var(--space-3);background:transparent;border:0;font-size:var(--font-size-sm)",
        ],
        [
          @html.span(label),
          if count is Some(total) {
            @html.span(class="skills-tab-count", total.to_string())
          } else {
            @html.nothing
          },
        ],
      ),
    )
  }
  @rui.tabs_list(
    variant=TabsLine,
    aria_label=ui(locale, Library),
    style=["flex-wrap:wrap;gap:var(--space-4);padding:0"],
    tabs,
  )
}

///|
fn list_page(
  locale~ : @i18n.Locale,
  state : State,
  input : Input,
  emit : @cmd.Emit[Msg],
  entries : Array[SkillEntry],
  menus : Map[String, @html.Html],
  selector : @html.Html,
  filter : @html.Html,
  native_toolbar~ : Bool,
) -> @html.Html {
  let discover = state.section is Discover
  let toolbar_state = state.toolbar(input, locale)
  let toolbar = @html.div(class="skills-toolbar", [
    if native_toolbar {
      @html.nothing
    } else {
      toolbar_state.tab_list(locale, emit)
    },
    @ui.search_field(
      id="skills-search",
      input_type=@html.InputType::Search,
      value=state.query,
      placeholder=ui(locale, Search),
      on_input=emit.map(value => QueryChanged(value)),
      disabled=!input.available(),
      attrs=@html.Attrs::build().data_set("focus-owner", ""),
      input_attrs=@html.Attrs::build().data_set("focus-target", ""),
    ),
    if !discover {
      filter
    } else {
      @html.nothing
    },
  ])
  let cards : Map[String, @html.Html] = Map([])
  let notices = if input.available() {
    notice_views(state, input, None)
  } else {
    []
  }
  for (message, error) in state.list_messages(input, entries) {
    notices.push(
      @html.div(
        class=if error { "skills-empty danger" } else { "skills-empty" },
        message,
      ),
    )
  }
  for entry in entries {
    let id = match entry {
      Available(item) => "market:\{item.registry.label()}"
      InstalledEntry(item, ..) => "installed:\{item.id}"
    }
    cards["\{input.library.key()}:\{id}"] = skill_card(
      locale,
      state,
      input.library,
      entry,
      menus,
      emit,
    )
  }
  let content = [@html.div(notices), @html.div(class="skills-grid", cards)]
  let tab = if discover { "discover" } else { "installed" }
  let results_attrs = if native_toolbar {
    @html.Attrs::build().aria_label(
      ui(locale, if discover { DiscoverLabel } else { InstalledLabel }),
    )
  } else {
    @html.Attrs::build()
  }
  @rui.tabs_root(
    class="skills-page",
    value=tab,
    style=["display:grid;gap:var(--space-4)"],
    [
      @html.div(class="skills-context", [
        selector,
        if native_toolbar {
          @html.nothing
        } else {
          @rui.button(
            variant=Ghost,
            class="skills-refresh",
            disabled=!toolbar_state.can_refresh,
            on_click=emit(RefreshCatalog),
            toolbar_state.refresh,
          )
        },
      ]),
      toolbar,
      @html.div(class="skills-results-region", [
        @html.div(class="skills-results-meta", [
          if !entries.is_empty() || state.installed_count(input) is Some(_) {
            @html.span(
              attrs=@html.Attrs::build().role("status"),
              ui(locale, Results(entries.length())),
            )
          } else {
            @html.nothing
          },
          if !state.query.is_blank() ||
            (!discover && !(state.filter is AllSkills)) {
            @rui.button(
              variant=Ghost,
              on_click=emit(ClearFilters),
              ui(locale, Clear),
            )
          } else {
            @html.nothing
          },
        ]),
        @rui.tabs_content(
          id="skills-results",
          value=tab,
          selected=true,
          labelledby?=if native_toolbar {
            None
          } else {
            Some("skills-tab-" + tab)
          },
          class="skills-results",
          attrs=results_attrs.on_scroll(event => {
            if event.current_target().to_option() is Some(target) &&
              target.to_element() is Some(results) {
              let scrolled = results.get_scroll_top() > 0.0
              if scrolled != results.has_attribute("data-scrolled") {
                if scrolled {
                  results.set_attribute("data-scrolled", "")
                } else {
                  results.remove_attribute("data-scrolled")
                }
              }
            }
            @cmd.none
          }),
          content,
        ),
      ]),
    ],
  )
}
