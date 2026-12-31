///|
test "starter cards provide four bracket-free localized titles and guided prompts across all locales" {
  let cards = starter_cards()
  assert_eq(cards.length(), 4)
  assert_eq(cards.map(card => card.id), ["slides", "game-3d", "report", "learn"])
  let locales : Array[@i18n.Locale] = [
    English,
    Spanish,
    SimplifiedChinese,
    TraditionalChinese,
    Japanese,
  ]
  for locale in locales {
    for card in cards {
      let title = ui(locale, card.title)
      let prompt = ui(locale, card.prompt)
      assert_false(title.trim().is_empty())
      assert_false(prompt.trim().is_empty())
      for bracket in ["[", "]", "【", "】"] {
        assert_false(prompt.contains(bracket))
      }
    }
  }
}
