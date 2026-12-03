// Feature-owned UI messages; both locales are exhaustive.

///|
priv enum UiMessage {
  EmptyWorkflows
}

///|
fn ui(locale : @i18n.Locale, message : UiMessage) -> String {
  match (locale, message) {
    (English, EmptyWorkflows) =>
      "No workflows yet. Workflows run with `subrun: true` appear here by subagent."
    (Spanish, EmptyWorkflows) =>
      "Sin flujos aún. Los flujos con `subrun: true` aparecerán aquí por subagente."
    (SimplifiedChinese, EmptyWorkflows) =>
      "暂无工作流。启用 `subrun: true` 运行的工作流将按子智能体显示于此。"
    (TraditionalChinese, EmptyWorkflows) =>
      "暫無工作流。啟用 `subrun: true` 執行的工作流將按子代理程式顯示於此。"
    (Japanese, EmptyWorkflows) =>
      "ワークフローはまだありません。`subrun: true` で実行されたワークフローがサブエージェントごとに表示されます。"
  }
}
