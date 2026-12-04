// Feature-owned UI messages; both locales are exhaustive.

///|
priv enum UiMessage {
  EmptyWorkflows
}

///|
fn ui(locale : @i18n.Locale, message : UiMessage) -> String {
  match (locale, message) {
    (English, EmptyWorkflows) => "No workflows yet."
    (Spanish, EmptyWorkflows) => "Aún no hay flujos de trabajo."
    (SimplifiedChinese, EmptyWorkflows) => "暂无工作流。"
    (TraditionalChinese, EmptyWorkflows) => "暫無工作流。"
    (Japanese, EmptyWorkflows) =>
      "ワークフローはまだありません。"
  }
}
