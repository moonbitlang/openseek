///|
pub fn Section::id(self : Section) -> String {
  match self {
    General => "general"
    Appearance => "appearance"
    Engine => "engine"
    Connectors => "connectors"
    Remote => "remote"
    Data => "data"
  }
}

///|
pub fn Section::label(self : Section, locale : @i18n.Locale) -> String {
  match self {
    General => @settings.text(locale, General)
    Appearance => @settings.text(locale, Appearance)
    Engine => @settings.text(locale, Engine)
    Connectors => "MCP"
    Remote => @settings.text(locale, Remote)
    Data => @settings.text(locale, Data)
  }
}

///|
pub fn Section::available(
  self : Section,
  desktop~ : Bool,
  host~ : Bool,
  account~ : Bool,
) -> Bool {
  match self {
    General | Appearance | Data => true
    Engine => host
    Connectors | Remote => desktop || account
  }
}

///|
fn settings_page(
  select : @cmd.Emit[Section],
  locale : @i18n.Locale,
  selected : Section,
  narrow : Bool,
  available : Array[Section],
  contents : Map[Section, @html.Html],
) -> @html.Html {
  let orientation = if narrow { @rui.TabsHorizontal } else { @rui.TabsVertical }
  let triggers : Array[@html.Html] = []
  let panels : Array[@html.Html] = []
  let mut previous_group = None
  for section in available {
    let group = match section {
      General | Appearance => 0
      Engine | Connectors | Remote => 1
      Data => 2
    }
    if previous_group is Some(previous) && previous != group {
      triggers.push(
        @rui.separator(
          orientation=if narrow { @rui.Vertical } else { @rui.Horizontal },
          style=[
            if narrow {
              "height:auto;margin:0 var(--space-1)"
            } else {
              "margin:var(--space-1) 0"
            },
          ],
        ),
      )
    }
    previous_group = Some(group)
    let value = section.id()
    let trigger_id = "settings-tab-" + value
    let panel_id = "settings-panel-" + value
    let label = section.label(locale)
    let icon = match section {
      General => @icons.icon_settings_gear
      Appearance => @icons.icon_palette
      Engine => @icons.icon_chip
      Connectors => @icons.icon_plug
      Remote => @icons.icon_server
      Data => @icons.icon_archive
    }
    triggers.push(
      @rui.tabs_trigger(
        value~,
        selected=section == selected,
        id=trigger_id,
        controls=panel_id,
        on_value_change=@cmd.Emit(_ => select(section)),
        class="settings-tab",
        style=[
          "flex:none;justify-content:flex-start;text-align:start;min-height:2.5em;padding:0.5em 0.75em;font-size:var(--font-size-md);white-space:var(--settings-tab-white-space,normal);overflow-wrap:anywhere",
        ],
        [@icons.icon(icon), @html.span(label)],
      ),
    )
    panels.push(
      @rui.tabs_content(
        value~,
        selected=section == selected,
        force_mount=contents.contains(section),
        id=panel_id,
        labelledby=trigger_id,
        class="settings-tab-panel dialog-content",
        style=["font-size:var(--font-size-md)"],
        [
          @html.div(
            class="form-layout",
            contents.get(section).unwrap_or(@html.nothing),
          ),
        ],
      ),
    )
  }
  @rui.tabs_root(
    value=selected.id(),
    orientation~,
    class="settings-page settings-tabs",
    style=[
      "display:grid;grid-template-columns:var(--settings-columns);grid-template-rows:var(--settings-rows);gap:0;align-items:stretch;height:100%;min-height:0",
    ],
    [
      @rui.tabs_list(
        orientation~,
        aria_label=@settings.text(locale, Preferences),
        class="settings-tab-list",
        style=[
          "width:auto;min-width:0;min-height:0;flex:none;gap:var(--space-2);border-radius:0;padding:var(--space-4);overflow:auto;background:transparent;align-items:stretch",
        ],
        triggers,
      ),
      @html.div(class="settings-tab-panels", panels),
    ],
  )
}
