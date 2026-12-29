///|
pub const DialogId : String = "keyboard-shortcuts-dialog"

///|
/// Abstract key token rendered with macOS symbols on Apple platforms and
/// standard key labels on Windows/Linux.
#derive(Eq, Debug)
pub(all) enum Key {
  Mod
  Ctrl
  Shift
  Literal(String)
}

///|
pub fn Key::label(self : Key, is_apple~ : Bool) -> String {
  match self {
    Mod => if is_apple { "⌘" } else { "Ctrl" }
    Ctrl => if is_apple { "⌃" } else { "Ctrl" }
    Shift => if is_apple { "⇧" } else { "Shift" }
    Literal(text) => text
  }
}

///|
#derive(Eq, Debug)
pub(all) struct Entry {
  label : String
  chords : Array[Array[String]]
}

///|
#derive(Eq, Debug)
pub(all) struct Section {
  id : String
  title : String
  wide : Bool
  entries : Array[Entry]
}

///|
fn render_chord(chord : Array[Key], is_apple~ : Bool) -> Array[String] {
  chord.map(key => key.label(is_apple~))
}

///|
fn terminal_chord() -> Array[Key] {
  [Ctrl, Literal("`")]
}

///|
fn hint(
  locale : @i18n.Locale,
  label : String,
  chord : Array[Key],
  is_apple~ : Bool,
) -> String {
  let keys = render_chord(chord, is_apple~).join(
    if is_apple {
      ""
    } else {
      "+"
    },
  )
  match locale {
    English | Spanish => "\{label} (\{keys})"
    SimplifiedChinese | TraditionalChinese | Japanese => "\{label}（\{keys}）"
  }
}

///|
pub fn edit_path_hint(
  locale : @i18n.Locale,
  label : String,
  is_apple~ : Bool,
) -> String {
  hint(locale, label, [Mod, Literal("L")], is_apple~)
}

///|
pub fn terminal_hint(
  locale : @i18n.Locale,
  label : String,
  is_apple~ : Bool,
) -> String {
  hint(locale, label, terminal_chord(), is_apple~)
}

///|
/// The keycap sequence for opening or closing the shortcuts cheat sheet.
pub fn trigger_keys(is_apple~ : Bool) -> Array[String] {
  [Mod.label(is_apple~), "/"]
}

///|
/// All keyboard shortcut groups documented for the current platform and shell.
pub fn sections(
  locale~ : @i18n.Locale,
  is_apple~ : Bool,
  is_desktop~ : Bool,
) -> Array[Section] {
  let item = (message : Message, chords : Array[Array[Key]]) => Entry::{
    label: text(locale, message),
    chords: chords.map(chord => render_chord(chord, is_apple~)),
  }
  let general : Array[Entry] = [
    item(NewConversation, [[Mod, Literal("N")]]),
    item(AddProject, [[Mod, Literal("O")]]),
    item(OpenSettings, [[Mod, Literal(".")]]),
    item(KeyboardShortcuts, [[Mod, Literal("/")]]),
    item(IncreaseFontSize, [[Mod, Literal("+")]]),
    item(DecreaseFontSize, [[Mod, Literal("-")]]),
  ]
  let navigation : Array[Entry] = [
    item(QuickOpenFiles, [[Mod, Literal("P")]]),
    item(QuickOpenSymbols, [[Mod, Literal("T")]]),
    item(SearchWorkspace, [[Mod, Shift, Literal("F")]]),
    item(ToggleSidebar, [[Mod, Literal("B")]]),
    item(ToggleRightPanel, [[Mod, Shift, Literal("B")]]),
    item(
      ToggleTerminal,
      if is_apple {
        [[Mod, Literal("J")], terminal_chord()]
      } else {
        [terminal_chord()]
      },
    ),
  ]
  if is_apple && is_desktop {
    navigation.push(item(CloseTabOrTerminal, [[Mod, Literal("W")]]))
  }
  let composer : Array[Entry] = [
    item(SendMessage, [[Literal("Enter")]]),
    item(InsertNewline, [[Shift, Literal("Enter")]]),
    item(AcceptPrediction, [[Literal("Tab")]]),
    item(PromptHistory, [[Literal("↑")], [Literal("↓")]]),
    item(MentionFileOrSymbol, [[Literal("@")], [Literal("#")]]),
    item(SlashCommands, [[Literal("/")]]),
  ]
  [
    {
      id: "general",
      title: text(locale, SectionGeneral),
      wide: false,
      entries: general,
    },
    {
      id: "navigation",
      title: text(locale, SectionNavigation),
      wide: false,
      entries: navigation,
    },
    {
      id: "composer",
      title: text(locale, SectionComposer),
      wide: true,
      entries: composer,
    },
  ]
}

///|
pub fn chord_view(keys : Array[String], compact~ : Bool = false) -> @html.Html {
  let keycap_class = if compact {
    "shortcut-keycap compact"
  } else {
    "shortcut-keycap"
  }
  @html.span(
    class="shortcut-chord",
    keys.map(key => @html.kbd(class=keycap_class, key)),
  )
}

///|
fn chords_view(chords : Array[Array[String]]) -> @html.Html {
  let children : Array[@html.Html] = []
  for index, chord in chords {
    if index > 0 {
      children.push(
        @html.span(
          class="shortcut-chord-sep",
          attrs=@html.Attrs::build().aria_hidden("true"),
          "/",
        ),
      )
    }
    children.push(chord_view(chord))
  }
  @html.span(class="shortcut-chords", children)
}

///|
fn section_view(section : Section) -> @html.Html {
  let section_class = if section.wide {
    "keyboard-shortcuts-section wide"
  } else {
    "keyboard-shortcuts-section"
  }
  let list_class = if section.wide {
    "keyboard-shortcuts-list two-column"
  } else {
    "keyboard-shortcuts-list"
  }
  let rows = section.entries.map(entry => {
    @html.li(class="keyboard-shortcuts-row", [
      @html.span(class="keyboard-shortcuts-label", entry.label),
      chords_view(entry.chords),
    ])
  })
  @html.section(
    class=section_class,
    attrs=@html.Attrs::build().data_set("shortcut-section", section.id),
    [
      @html.h3(class="keyboard-shortcuts-heading", section.title),
      @html.ul(class=list_class, rows),
    ],
  )
}

///|
fn footer_view(locale : @i18n.Locale, is_apple~ : Bool) -> @html.Html {
  let toggle_children : Array[@html.Html] = []
  let prefix = text(locale, FooterTogglePrefix)
  if !prefix.is_empty() {
    toggle_children.push(@html.span(prefix))
  }
  toggle_children.push(chord_view(trigger_keys(is_apple~), compact=true))
  let suffix = text(locale, FooterToggleSuffix)
  if !suffix.is_empty() {
    toggle_children.push(@html.span(suffix))
  }
  @html.div(class="keyboard-shortcuts-footer", [
    @html.span(class="keyboard-shortcuts-hint", toggle_children),
    @html.span(class="keyboard-shortcuts-hint", [
      chord_view(["Esc"], compact=true),
      @html.span(text(locale, FooterClose)),
    ]),
  ])
}

///|
/// Controlled top-layer modal cheat sheet listing the app's keyboard
/// shortcuts, lazily mounted via `ui/modal` only while `open` is `true`.
pub fn component(
  open~ : @rabbita.Val[Bool],
  locale~ : @rabbita.Val[@i18n.Locale],
  is_apple~ : Bool,
  is_desktop~ : Bool,
  on_close~ : @cmd.Cmd,
  on_open_sub? : (@cmd.Cmd) -> @sub.Sub,
) -> @rabbita.Val[@html.Html] {
  @modal.view(
    id=DialogId,
    target=open.map(open => if open { Some(()) } else { None }),
    on_close~,
    on_open_sub?,
    class="dialog-scroll-layout dialog-surface keyboard-shortcuts-dialog",
    children=(modal, _) => {
      locale.view(locale => {
        let groups = sections(locale~, is_apple~, is_desktop~).map(section_view)
        @html.fragment([
          @modal.header([
            @modal.title(modal~, text(locale, Title)),
            @modal.close_button(
              modal~,
              aria_label=text(locale, CloseLabel),
              title=text(locale, CloseLabel),
              @icons.icon(@icons.icon_close),
            ),
          ]),
          @html.div(
            class="dialog-scroll-body dialog-content keyboard-shortcuts-body",
            [
              @html.div(class="keyboard-shortcuts-grid", groups),
              footer_view(locale, is_apple~),
            ],
          ),
        ])
      })
    },
  )
}
