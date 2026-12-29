///|
fn search_label(locale : @i18n.Locale) -> String {
  match locale {
    English => "Search conversations"
    SimplifiedChinese => "搜索对话"
    TraditionalChinese => "搜尋對話"
    Japanese => "チャットを検索"
    Spanish => "Buscar conversaciones"
  }
}

///|
fn clear_label(locale : @i18n.Locale) -> String {
  match locale {
    English => "Clear search"
    SimplifiedChinese => "清除搜索"
    TraditionalChinese => "清除搜尋"
    Japanese => "検索をクリア"
    Spanish => "Borrar búsqueda"
  }
}

///|
pub fn Model::view(
  self : Model,
  locale : @i18n.Locale,
  emit : @cmd.Emit[Msg],
) -> @html.Html {
  let trailing = if self.query.is_empty() {
    None
  } else {
    Some(
      @ui.icon_button(
        clear_label(locale),
        @icons.icon(@icons.icon_close),
        compact=true,
        class="sidebar-search-clear",
        on_click=emit(Clear),
      ),
    )
  }
  @ui.search_field(
    class="sidebar-search",
    id="session-search-input",
    value=self.query,
    placeholder=@messages.text(locale, SearchConversations),
    label=search_label(locale),
    on_input=emit.map(query => Changed(query)),
    trailing?,
    input_attrs=@html.Attrs::build().on_keydown(event => {
      if event.is_composing() {
        return @cmd.none
      }
      match event.key() {
        "Escape" => {
          event.prevent_default()
          emit(Clear)
        }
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
          emit(Pick)
        }
        _ => @cmd.none
      }
    }),
  )
}
