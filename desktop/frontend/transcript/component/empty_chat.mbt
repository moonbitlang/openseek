///|
extern "js" fn random_index(count : Int32) -> Int32 =
  #|count => Math.floor(Math.random() * count)

///|
/// Sample once per mounted empty chat, not on each composer update.
pub fn empty_chat_view(locale : @i18n.Locale, identity : String) -> @html.Html {
  @html.memo((identity, locale.tag()), _ => {
    let prompts : Array[UiMessage] = [WhatDo, AnyIdeas, WhereToStart]
    let prompt = prompts[random_index(prompts.length())]
    @html.div(class="empty", [
      @html.div(class="empty-badge", [@icons.icon(@icons.icon_logo)]),
      @html.h2(class="empty-title", ui(locale, prompt)),
    ])
  })
}
