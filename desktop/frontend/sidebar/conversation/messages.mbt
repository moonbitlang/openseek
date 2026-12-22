// Feature-owned UI messages; both locales are exhaustive.

///|
priv enum UiMessage {
  PinLabel
  PinConversation
  UnpinLabel
  UnpinConversation
  PinnedLabel
  RenameLabel
  RenameConversation
  ArchiveLabel
  ArchiveConversation
  RestoreLabel
  RestoreConversation
  DeleteLabel
  DeletePermanently
  DeleteUnavailable
  LoadingMessages
  ConversationLoadFailed
  RunningLabel
  NeedsInput
  CompletedUnread
  FailedUnread
  StoppedUnread
  EndedUnread
  PullRequestOpen
  PullRequestDraft
  PullRequestMerged
  PullRequestClosed
  PullRequestAttached
  PullRequestSummaryMulti(Int32, String)
  YouPrefix
}

///|
pub fn menu_labels(locale : @i18n.Locale) -> Map[String, Json] {
  {
    "pin": Json::string(ui(locale, PinLabel)),
    "unpin": Json::string(ui(locale, UnpinLabel)),
    "rename": Json::string(
      ui(locale, RenameLabel).trim_end(chars="…").to_owned(),
    ),
    "archive": Json::string(ui(locale, ArchiveLabel)),
    "delete": Json::string(
      ui(locale, DeleteLabel).trim_end(chars="…").to_owned(),
    ),
  }
}

///|
fn ui(locale : @i18n.Locale, message : UiMessage) -> String {
  match (locale, message) {
    (English, PinLabel) => "Pin"
    (Spanish, PinLabel) => "Fijar"
    (SimplifiedChinese, PinLabel) => "置顶"
    (TraditionalChinese, PinLabel) => "釘選"
    (Japanese, PinLabel) => "ピン留め"
    (English, PinConversation) => "Pin conversation to top"
    (Spanish, PinConversation) => "Fijar conversación arriba"
    (SimplifiedChinese, PinConversation) => "置顶对话"
    (TraditionalChinese, PinConversation) => "釘選對話"
    (Japanese, PinConversation) => "チャットを上にピン留め"
    (English, UnpinLabel) => "Unpin"
    (Spanish, UnpinLabel) => "Desfijar"
    (SimplifiedChinese, UnpinLabel) => "取消置顶"
    (TraditionalChinese, UnpinLabel) => "取消釘選"
    (Japanese, UnpinLabel) => "ピン留めを解除"
    (English, UnpinConversation) => "Unpin conversation"
    (Spanish, UnpinConversation) => "Desfijar conversación"
    (SimplifiedChinese, UnpinConversation) => "取消置顶对话"
    (TraditionalChinese, UnpinConversation) => "取消釘選對話"
    (Japanese, UnpinConversation) => "チャットのピン留めを解除"
    (English, PinnedLabel) => "Pinned"
    (Spanish, PinnedLabel) => "Fijada"
    (SimplifiedChinese, PinnedLabel) => "已置顶"
    (TraditionalChinese, PinnedLabel) => "已釘選"
    (Japanese, PinnedLabel) => "ピン留め済み"
    (English, RenameLabel) => "Rename…"
    (Spanish, RenameLabel) => "Cambiar nombre…"
    (SimplifiedChinese, RenameLabel) => "重命名…"
    (TraditionalChinese, RenameLabel) => "重新命名…"
    (Japanese, RenameLabel) => "名前を変更…"
    (English, RenameConversation) => "Rename conversation"
    (Spanish, RenameConversation) => "Cambiar nombre de la conversación"
    (SimplifiedChinese, RenameConversation) => "重命名对话"
    (TraditionalChinese, RenameConversation) => "重新命名對話"
    (Japanese, RenameConversation) => "チャット名を変更"
    (English, ArchiveLabel) => "Archive"
    (Spanish, ArchiveLabel) => "Archivar"
    (SimplifiedChinese, ArchiveLabel) => "归档"
    (TraditionalChinese, ArchiveLabel) => "歸檔"
    (Japanese, ArchiveLabel) => "アーカイブ"
    (English, ArchiveConversation) => "Archive conversation"
    (Spanish, ArchiveConversation) => "Archivar conversación"
    (SimplifiedChinese, ArchiveConversation) => "归档对话"
    (TraditionalChinese, ArchiveConversation) => "歸檔對話"
    (Japanese, ArchiveConversation) => "チャットをアーカイブ"
    (English, RestoreLabel) => "Restore"
    (Spanish, RestoreLabel) => "Restaurar"
    (SimplifiedChinese, RestoreLabel) => "恢复"
    (TraditionalChinese, RestoreLabel) => "恢復"
    (Japanese, RestoreLabel) => "復元"
    (English, RestoreConversation) => "Restore conversation"
    (Spanish, RestoreConversation) => "Restaurar conversación"
    (SimplifiedChinese, RestoreConversation) => "恢复对话"
    (TraditionalChinese, RestoreConversation) => "恢復對話"
    (Japanese, RestoreConversation) => "チャットを復元"
    (English, DeleteLabel) => "Delete…"
    (Spanish, DeleteLabel) => "Eliminar…"
    (SimplifiedChinese, DeleteLabel) => "删除…"
    (TraditionalChinese, DeleteLabel) => "刪除…"
    (Japanese, DeleteLabel) => "削除…"
    (English, DeletePermanently) => "Permanently delete conversation"
    (Spanish, DeletePermanently) => "Eliminar conversación de forma permanente"
    (SimplifiedChinese, DeletePermanently) => "永久删除对话"
    (TraditionalChinese, DeletePermanently) => "永久刪除對話"
    (Japanese, DeletePermanently) => "チャットを完全に削除"
    (English, DeleteUnavailable) =>
      "Permanent deletion is unavailable for this conversation source"
    (Spanish, DeleteUnavailable) =>
      "La eliminación permanente no está disponible para este origen de conversación"
    (SimplifiedChinese, DeleteUnavailable) =>
      "此对话来源不支持永久删除"
    (TraditionalChinese, DeleteUnavailable) =>
      "此對話來源不支援永久刪除"
    (Japanese, DeleteUnavailable) =>
      "このチャットのソースは完全削除に対応していません"
    (English, LoadingMessages) => "Loading messages"
    (Spanish, LoadingMessages) => "Cargando mensajes"
    (SimplifiedChinese, LoadingMessages) => "正在加载消息"
    (TraditionalChinese, LoadingMessages) => "正在載入訊息"
    (Japanese, LoadingMessages) => "メッセージを読み込み中"
    (English, ConversationLoadFailed) => "Conversation failed to load"
    (Spanish, ConversationLoadFailed) => "No se pudo cargar la conversación"
    (SimplifiedChinese, ConversationLoadFailed) => "对话加载失败"
    (TraditionalChinese, ConversationLoadFailed) => "對話載入失敗"
    (Japanese, ConversationLoadFailed) =>
      "チャットの読み込みに失敗しました"
    (English, RunningLabel) => "Running"
    (Spanish, RunningLabel) => "En ejecución"
    (SimplifiedChinese, RunningLabel) => "运行中"
    (TraditionalChinese, RunningLabel) => "執行中"
    (Japanese, RunningLabel) => "実行中"
    (English, NeedsInput) => "Needs your input"
    (Spanish, NeedsInput) => "Necesita tu respuesta"
    (SimplifiedChinese, NeedsInput) => "需要你的输入"
    (TraditionalChinese, NeedsInput) => "需要你的輸入"
    (Japanese, NeedsInput) => "入力が必要です"
    (English, CompletedUnread) => "Completed — unread"
    (Spanish, CompletedUnread) => "Completado — sin leer"
    (SimplifiedChinese, CompletedUnread) => "已完成 — 未读"
    (TraditionalChinese, CompletedUnread) => "已完成 — 未讀"
    (Japanese, CompletedUnread) => "完了 — 未読"
    (English, FailedUnread) => "Failed — unread"
    (Spanish, FailedUnread) => "Falló — sin leer"
    (SimplifiedChinese, FailedUnread) => "失败 — 未读"
    (TraditionalChinese, FailedUnread) => "失敗 — 未讀"
    (Japanese, FailedUnread) => "失敗 — 未読"
    (English, StoppedUnread) => "Stopped — unread"
    (Spanish, StoppedUnread) => "Detenido — sin leer"
    (SimplifiedChinese, StoppedUnread) => "已停止 — 未读"
    (TraditionalChinese, StoppedUnread) => "已停止 — 未讀"
    (Japanese, StoppedUnread) => "停止済み — 未読"
    (English, EndedUnread) => "Ended — unread"
    (Spanish, EndedUnread) => "Terminado — sin leer"
    (SimplifiedChinese, EndedUnread) => "已结束 — 未读"
    (TraditionalChinese, EndedUnread) => "已結束 — 未讀"
    (Japanese, EndedUnread) => "終了済み — 未読"
    (English, PullRequestOpen) => "Open pull request"
    (Spanish, PullRequestOpen) => "Pull request abierto"
    (SimplifiedChinese, PullRequestOpen) => "待处理的 PR"
    (TraditionalChinese, PullRequestOpen) => "開啟中的 PR"
    (Japanese, PullRequestOpen) => "オープン中の PR"
    (English, PullRequestDraft) => "Draft pull request"
    (Spanish, PullRequestDraft) => "Pull request en borrador"
    (SimplifiedChinese, PullRequestDraft) => "草稿 PR"
    (TraditionalChinese, PullRequestDraft) => "草稿 PR"
    (Japanese, PullRequestDraft) => "ドラフト PR"
    (English, PullRequestMerged) => "Merged pull request"
    (Spanish, PullRequestMerged) => "Pull request fusionado"
    (SimplifiedChinese, PullRequestMerged) => "已合并的 PR"
    (TraditionalChinese, PullRequestMerged) => "已合併的 PR"
    (Japanese, PullRequestMerged) => "マージ済みの PR"
    (English, PullRequestClosed) => "Closed pull request"
    (Spanish, PullRequestClosed) => "Pull request cerrado"
    (SimplifiedChinese, PullRequestClosed) => "已关闭的 PR"
    (TraditionalChinese, PullRequestClosed) => "已關閉的 PR"
    (Japanese, PullRequestClosed) => "クローズ済みの PR"
    (English, PullRequestAttached) => "Attached pull request"
    (Spanish, PullRequestAttached) => "Pull request adjunto"
    (SimplifiedChinese, PullRequestAttached) => "已关联的 PR"
    (TraditionalChinese, PullRequestAttached) => "已關聯的 PR"
    (Japanese, PullRequestAttached) => "関連付けられた PR"
    (English, PullRequestSummaryMulti(count, state)) =>
      "\{count} pull requests (\{state})"
    (Spanish, PullRequestSummaryMulti(count, state)) =>
      "\{count} pull requests (\{state})"
    (SimplifiedChinese, PullRequestSummaryMulti(count, state)) =>
      "\{count} 个 PR（\{state}）"
    (TraditionalChinese, PullRequestSummaryMulti(count, state)) =>
      "\{count} 個 PR（\{state}）"
    (Japanese, PullRequestSummaryMulti(count, state)) =>
      "\{count} 件の PR（\{state}）"
    (English, YouPrefix) => "You: "
    (Spanish, YouPrefix) => "Tú: "
    (SimplifiedChinese, YouPrefix) => "你："
    (TraditionalChinese, YouPrefix) => "你："
    (Japanese, YouPrefix) => "あなた："
  }
}
