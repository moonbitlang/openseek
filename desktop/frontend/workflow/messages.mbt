// Feature-owned UI messages; both locales are exhaustive.

///|
priv enum UiMessage {
  EmptyWorkflows
}

///|
fn ui(locale : @i18n.Locale, message : UiMessage) -> String {
  match (locale, message) {
    (English, EmptyWorkflows) =>
      "No workflows in the loaded messages or background jobs."
    (Spanish, EmptyWorkflows) =>
      "No hay flujos de trabajo en los mensajes cargados ni en las tareas en segundo plano."
    (SimplifiedChinese, EmptyWorkflows) =>
      "已加载的聊天记录和后台任务中没有工作流。"
    (TraditionalChinese, EmptyWorkflows) =>
      "已載入的聊天記錄和背景工作中沒有工作流程。"
    (Japanese, EmptyWorkflows) =>
      "読み込み済みのメッセージとバックグラウンドジョブにワークフローはありません。"
  }
}
