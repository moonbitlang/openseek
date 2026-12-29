///|
priv enum Label {
  FindPlaceholder
  PreviousMatch
  NextMatch
  CloseFind
}

///|
fn label_text(locale : @i18n.Locale, label : Label) -> String {
  match (locale, label) {
    (SimplifiedChinese, FindPlaceholder) => "查找"
    (TraditionalChinese, FindPlaceholder) => "尋找"
    (Japanese, FindPlaceholder) => "検索"
    (Spanish, FindPlaceholder) => "Buscar"
    (English, FindPlaceholder) => "Find"
    (SimplifiedChinese, PreviousMatch) => "上一个匹配项"
    (TraditionalChinese, PreviousMatch) => "上一個符合項目"
    (Japanese, PreviousMatch) => "前の一致"
    (Spanish, PreviousMatch) => "Coincidencia anterior"
    (English, PreviousMatch) => "Previous match"
    (SimplifiedChinese, NextMatch) => "下一个匹配项"
    (TraditionalChinese, NextMatch) => "下一個符合項目"
    (Japanese, NextMatch) => "次の一致"
    (Spanish, NextMatch) => "Coincidencia siguiente"
    (English, NextMatch) => "Next match"
    (SimplifiedChinese, CloseFind) => "关闭查找"
    (TraditionalChinese, CloseFind) => "關閉尋找"
    (Japanese, CloseFind) => "検索を閉じる"
    (Spanish, CloseFind) => "Cerrar búsqueda"
    (English, CloseFind) => "Close find"
  }
}

///|
pub fn view(
  locale~ : @i18n.Locale = English,
  state : State,
  emit : @cmd.Emit[Msg],
) -> @html.Html {
  guard state.open else { return @html.nothing }
  let no_matches = state.total <= 0
  let find_label = label_text(locale, FindPlaceholder)
  @html.div(
    class=if !state.query.is_empty() && no_matches {
      "page-find-bar no-matches"
    } else {
      "page-find-bar"
    },
    attrs=@html.Attrs::build()
      .role("search")
      .aria_label(find_label)
      .data_set("find-target", state.target.wire()),
    [
      @icons.icon(@icons.icon_search),
      @html.input(
        class="page-find-input",
        input_type=@html.InputType::Text,
        value=state.query,
        placeholder=find_label,
        on_input=emit.map(value => QueryChanged(value)),
        attrs=@html.Attrs::build()
          .id(InputId)
          .aria_label(find_label)
          .on_keydown((event : @dom.KeyboardEvent) => {
            if event.is_composing() {
              @cmd.none
            } else if event.key() == "Enter" {
              event.prevent_default()
              event.stop_propagation()
              emit(Step(event.shift_key()))
            } else if event.key() == "Escape" {
              event.prevent_default()
              event.stop_propagation()
              emit(Close)
            } else {
              @cmd.none
            }
          }),
      ),
      if state.query.is_empty() {
        @html.nothing
      } else {
        @html.span(
          class="page-find-count",
          attrs=@html.Attrs::build().aria_live("polite"),
          "\{state.current} / \{state.total}",
        )
      },
      @ui.icon_button(
        label_text(locale, PreviousMatch),
        @icons.icon(@icons.icon_arrow_up),
        compact=true,
        disabled=no_matches,
        on_click=emit(Step(true)),
      ),
      @ui.icon_button(
        label_text(locale, NextMatch),
        @icons.icon(@icons.icon_arrow_down),
        compact=true,
        disabled=no_matches,
        on_click=emit(Step(false)),
      ),
      @ui.icon_button(
        label_text(locale, CloseFind),
        @icons.icon(@icons.icon_close),
        compact=true,
        on_click=emit(Close),
      ),
    ],
  )
}

///|
pub fn component(
  state : @rabbita.Val[State],
  emit : @cmd.Emit[Msg],
  locale : @rabbita.Val[@i18n.Locale],
) -> @rabbita.Val[@html.Html] {
  state.view2(locale, (state, locale) => view(locale~, state, emit))
}
