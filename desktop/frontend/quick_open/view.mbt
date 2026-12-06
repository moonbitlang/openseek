// The palette's markup and after-render focus and dismissal handling.

///|
const DialogId : String = "quick-open-dialog"

///|
const InputId : String = "quick-open-input"

///|
const ListId : String = "quick-open-list"

///|
fn row_id(index : Int32) -> String {
  "quick-open-row-\{index}"
}

///|
/// Open the palette and focus its input after rendering the search run.
fn focus_after_render() -> @cmd.Cmd {
  @cmd.batch([
    @dialog.show(DialogId),
    @cmd.custom_cmd(
      _ => {
        if @dom.document().get_element_by_id(InputId).to_option() is Some(input) {
          if input.to_html_element() is Some(element) {
            element.focus()
          }
        }
      },
      kind=@cmd.after_render,
    ),
  ])
}

///|
fn dismiss_if_closed(emit : @cmd.Emit[Msg]) -> @cmd.Cmd {
  // A pick retires its run immediately, but native `close` arrives later.
  // Let any show queued by the next shortcut run before checking that close.
  @cmd.custom_cmd(
    scheduler => {
      if @dom.document().get_element_by_id(DialogId).to_option() is Some(node) &&
        node.to_html_dialog_element() is Some(dialog) &&
        !dialog.open() {
        scheduler.add(emit(Dismiss))
      }
    },
    kind=@cmd.after_render,
  )
}

///|
fn scroll_selection_after_render(index : Int32) -> @cmd.Cmd {
  @cmd.custom_cmd(
    _ => {
      if @dom.document().get_element_by_id(row_id(index)).to_option()
        is Some(row) {
        row.scroll_into_view_with_options(block="nearest", inline="nearest")
      }
    },
    kind=@cmd.after_render,
  )
}

///|
/// Codicon class for the LSP `SymbolKind` wire value, following VS Code's
/// `SYMBOL_ICON_IDS`. Upstream aliases share one glyph: module/namespace/
/// package/object, method/function/constructor, and boolean/null.
fn symbol_kind_icon_class(kind : Int32?) -> String {
  match kind {
    Some(1) => "codicon-symbol-file"
    Some(2) => "codicon-symbol-module"
    Some(3) => "codicon-symbol-namespace"
    Some(4) => "codicon-symbol-package"
    Some(5) => "codicon-symbol-class"
    Some(6) => "codicon-symbol-method"
    Some(7) => "codicon-symbol-property"
    Some(8) => "codicon-symbol-field"
    Some(9) => "codicon-symbol-constructor"
    Some(10) => "codicon-symbol-enum"
    Some(11) => "codicon-symbol-interface"
    Some(12) => "codicon-symbol-function"
    Some(13) => "codicon-symbol-variable"
    Some(14) => "codicon-symbol-constant"
    Some(15) => "codicon-symbol-string"
    Some(16) => "codicon-symbol-number"
    Some(17) => "codicon-symbol-boolean"
    Some(18) => "codicon-symbol-array"
    Some(19) => "codicon-symbol-object"
    Some(20) => "codicon-symbol-key"
    Some(21) => "codicon-symbol-null"
    Some(22) => "codicon-symbol-enum-member"
    Some(23) => "codicon-symbol-struct"
    Some(24) => "codicon-symbol-event"
    Some(25) => "codicon-symbol-operator"
    Some(26) => "codicon-symbol-type-parameter"
    _ => "codicon-symbol-misc"
  }
}

///|
fn Item::icon_class(self : Item) -> String {
  match self {
    FileRow(_) => "codicon-symbol-file"
    SymbolRow(symbol) => symbol_kind_icon_class(symbol.kind)
  }
}

///|
fn key_attrs(emit : @cmd.Emit[Msg], selected : Int32?) -> @html.Attrs {
  @html.Attrs::build().on_keydown(event => {
    if event.is_composing() {
      return @cmd.none
    }
    match event.key() {
      "ArrowDown" => {
        event.prevent_default()
        emit(Move(1))
      }
      "ArrowUp" => {
        event.prevent_default()
        emit(Move(-1))
      }
      "Enter" => {
        event.prevent_default()
        // Keyboard and pointer acceptance use the same validated row message,
        // so the shell sees one accept path and one panel reconciliation.
        match selected {
          Some(index) => emit(Pick(index))
          None => @cmd.none
        }
      }
      _ => @cmd.none
    }
  })
}

///|
fn empty_view(open : Open, locale : @i18n.Locale) -> @html.Html {
  let (class, message) = match (open.phase, open.provider()) {
    (Debouncing | Loading, Files) =>
      ("quick-open-empty", Message::IndexingFiles.text(locale))
    (Debouncing | Loading, Symbols) =>
      ("quick-open-empty", Message::SearchingSymbols.text(locale))
    (Failed, Files) =>
      ("quick-open-empty error", Message::FileSearchFailed.text(locale))
    (Failed, Symbols) =>
      ("quick-open-empty error", Message::SymbolSearchFailed.text(locale))
    (Ready, Files) => ("quick-open-empty", Message::NoFiles.text(locale))
    (Ready, Symbols) => ("quick-open-empty", Message::NoSymbols.text(locale))
  }
  @html.div(
    class~,
    attrs=@html.Attrs::build().role("status").aria_live("polite"),
    message,
  )
}

///|
fn State::view(
  self : State,
  emit : @cmd.Emit[Msg],
  locale : @i18n.Locale,
) -> @html.Html {
  let label = if self.open is Some(open) && open.provider() is Symbols {
    Message::SearchWorkspaceSymbols.text(locale)
  } else {
    Message::SearchWorkspaceFiles.text(locale)
  }
  @rui.dialog(
    id=DialogId,
    class="dialog-size-medium",
    show_close=false,
    on_close=_ => dismiss_if_closed(emit),
    attrs=@html.Attrs::build().aria_label(label),
    self.open
    .map(open => dialog_contents(emit, open, locale, label))
    .unwrap_or(@html.nothing),
  )
}

///|
fn dialog_contents(
  emit : @cmd.Emit[Msg],
  open : Open,
  locale : @i18n.Locale,
  dialog_label : String,
) -> @html.Html {
  let selected = if open.current() is Some(_) {
    Some(open.selected)
  } else {
    None
  }
  let active_id = selected.map(index => row_id(index)).unwrap_or("")
  let (placeholder, group_label) = if open.provider() is Files {
    (Message::SearchFiles.text(locale), Message::Files.text(locale))
  } else {
    (Message::SearchSymbols.text(locale), Message::Symbols.text(locale))
  }
  let base_input_attrs = key_attrs(emit, selected)
    .id(InputId)
    .role("combobox")
    .aria_label(dialog_label)
    .aria_controls(ListId)
    .aria_expanded("true")
    .aria_autocomplete("list")
    .aria_keyshortcuts("Meta+P Control+P Meta+T Control+T")
    .data_set("focus-owner", "")
  let input_attrs = if active_id.is_empty() {
    base_input_attrs
  } else {
    base_input_attrs.aria_activedescendant(active_id)
  }
  let rows : Array[@html.Html] = [
    for index, item in open.items => {
      let selected = index == open.selected
      @html.div(
        class=if selected {
          "quick-open-row selected"
        } else {
          "quick-open-row"
        },
        attrs=@html.Attrs::build()
          .id(row_id(index))
          .role("option")
          .aria_selected(if selected { "true" } else { "false" })
          .on_mouseenter(_ => emit(Select(index)))
          .on_mousedown(event => {
            event.prevent_default()
            emit(Pick(index))
          }),
        [
          @html.span(
            class="quick-open-kind codicon \{item.icon_class()}",
            attrs=@html.Attrs::build().aria_hidden("true"),
            ([] : Array[@html.Html]),
          ),
          @html.div(class="quick-open-row-text", [
            @html.div(class="quick-open-name", item.name()),
            @html.div(class="quick-open-detail", item.detail()),
          ]),
        ],
      )
    }
  ]
  let list_children = if rows.is_empty() {
    [empty_view(open, locale)]
  } else {
    rows
  }
  let list_busy = match open.phase {
    Debouncing | Loading => "true"
    _ => "false"
  }
  @html.div([
    @rui.input_group(class="quick-open-input-wrap", [
      @rui.input_group_addon(for_=InputId, @icons.icon(@icons.icon_search)),
      @rui.input_group_input(
        input_type=@html.InputType::Text,
        value=open.value,
        placeholder~,
        on_input=emit.map(value => ValueChanged(value)),
        attrs=input_attrs,
      ),
    ]),
    @html.div(
      class="quick-open-group-label",
      attrs=@html.Attrs::build().id("quick-open-group-label"),
      group_label,
    ),
    @html.div(
      class="quick-open-list",
      attrs=@html.Attrs::build()
        .id(ListId)
        .role("listbox")
        .aria_labelledby("quick-open-group-label")
        .aria_busy(list_busy),
      list_children,
    ),
  ])
}
