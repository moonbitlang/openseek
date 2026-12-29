///|
// language = javascript
extern "js" fn random_index(count : Int32) -> Int32 =
  #|count => Math.floor(Math.random() * count)

///|
priv struct StarterCard {
  id : String
  title : UiMessage
  prompt : UiMessage
  glyph : () -> @html.Html
}

///|
fn starter_cards() -> Array[StarterCard] {
  [
    {
      id: "slides",
      title: CardSlidesTitle,
      prompt: CardSlidesPrompt,
      glyph: @icons.icon_preview,
    },
    {
      id: "game-3d",
      title: CardGame3dTitle,
      prompt: CardGame3dPrompt,
      glyph: @icons.icon_package,
    },
    {
      id: "report",
      title: CardReportTitle,
      prompt: CardReportPrompt,
      glyph: @icons.icon_graph_line,
    },
    {
      id: "learn",
      title: CardLearnTitle,
      prompt: CardLearnPrompt,
      glyph: @icons.icon_book,
    },
  ]
}

///|
fn starter_pill_view(
  locale : @i18n.Locale,
  card : StarterCard,
  select_prompt : @cmd.Emit[String]?,
) -> @html.Html {
  let title = ui(locale, card.title)
  let prompt = ui(locale, card.prompt)
  let base_attrs = @html.Attrs::build()
    .type_("button")
    .data_set("prompt-card", card.id)
    .disabled(select_prompt is None)
  let attrs = match select_prompt {
    Some(select) => base_attrs.on_click(_ => select(prompt))
    None => base_attrs
  }
  @html.button(class="prompt-pill", attrs~, [
    @icons.icon(card.glyph),
    @html.span(class="prompt-pill-label", title),
  ])
}

///|
/// Sample once per mounted empty chat, not on each composer update.
pub fn empty_chat_view(
  locale : @i18n.Locale,
  identity : String,
  select_prompt? : @cmd.Emit[String],
) -> @html.Html {
  let interactive = select_prompt is Some(_)
  @html.memo((identity, locale.tag(), interactive), _ => {
    let prompts : Array[UiMessage] = [WhatDo, AnyIdeas, WhereToStart]
    let prompt = prompts[random_index(prompts.length())]
    @html.div(class="empty", [
      @html.div(class="empty-badge", [@icons.icon(@icons.icon_logo)]),
      @html.h2(class="empty-title", ui(locale, prompt)),
      @html.div(
        class="prompt-pills",
        starter_cards().map(card => {
          starter_pill_view(locale, card, select_prompt)
        }),
      ),
    ])
  })
}
