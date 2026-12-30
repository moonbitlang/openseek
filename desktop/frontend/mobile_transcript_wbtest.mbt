///|
test "/view toggles the conversation preference and Cloud history on any screen" {
  let dispatch = test_dispatch()
  for base in [test_model(), integrated_cloud_model()] {
    let narrow = { ..base, narrow: true, }
    let (_, minimal) = update(dispatch, MinimalTranscriptChanged(true), narrow)
    let input = minimal.composer_input()
    let view = input.slash_commands
      .iter()
      .find_first(cmd => cmd.label == "/view")
      .unwrap()
    assert_true(view.prompt is None)
    let toggle = ComposerAction(
      @composer.SlashCommand(identity=input.identity, command=view.command),
    )
    let (_, detailed) = update(dispatch, toggle, minimal)
    assert_false(detailed.display.minimal_transcript)
    assert_true(detailed.cloud.history_view is Detail)
    let (_, restored) = update(dispatch, toggle, { ..detailed, narrow: false, })
    assert_true(restored.display.minimal_transcript)
    assert_true(restored.cloud.history_view is Minimal)
  }
}
