///|
#derive(Eq)
priv enum NoticeMessage {
  SaveSettings(String)
  WorkspaceFailure(String)
  ProjectNoLongerListed
  ProjectSwitchDisconnected
  SaveWorkspace(String, String)
  ListWorktrees(String, String)
  ArchiveFailure(String)
  DeleteFailure(String)
  ListSessions(String)
  LanguageStorageFailure(String)
  RenameFailure(ConversationRenameFailure)
  ReviewSelectionUnavailable
  ReviewSelectionMismatch
  ReviewLoadFailed(String)
  AccountDeletionStarted
  AccountDeletionCleanupWarning(String)
  AccountSignOutCleanupWarning(String)
  AccountDeletionFailed(AccountDeleteError)
}

///|
fn rename_failure_text(
  locale : @i18n.Locale,
  failure : ConversationRenameFailure,
) -> String {
  match (locale, failure) {
    (_, Bridge(problem)) => problem.text(locale)
    (_, Cloud(problem)) => problem.text(locale)
    (English, UnavailableChannel) => "Conversation channel is unavailable"
    (Spanish, UnavailableChannel) =>
      "El canal de la conversación no está disponible"
    (SimplifiedChinese, UnavailableChannel) => "对话连接不可用"
    (TraditionalChinese, UnavailableChannel) => "對話連線不可用"
    (Japanese, UnavailableChannel) =>
      "チャットの接続が利用できません"
    (English, UnavailableWorkspace) => "Conversation workspace is unavailable"
    (Spanish, UnavailableWorkspace) =>
      "El espacio de trabajo de la conversación no está disponible"
    (SimplifiedChinese, UnavailableWorkspace) => "对话工作区不可用"
    (TraditionalChinese, UnavailableWorkspace) => "對話工作區不可用"
    (Japanese, UnavailableWorkspace) =>
      "チャットのワークスペースが利用できません"
    (English, UnsupportedConversation) => "This conversation cannot be renamed"
    (Spanish, UnsupportedConversation) =>
      "No se puede cambiar el nombre de esta conversación"
    (SimplifiedChinese, UnsupportedConversation) => "无法重命名此对话"
    (TraditionalChinese, UnsupportedConversation) =>
      "無法重新命名此對話"
    (Japanese, UnsupportedConversation) =>
      "このチャットの名前を変更できません"
  }
}

///|
fn notice_text(locale : @i18n.Locale, message : NoticeMessage) -> String {
  match (locale, message) {
    (_, LanguageStorageFailure(detail)) =>
      @settings.text(locale, LanguageStorageFailed(detail))
    (English, RenameFailure(failure)) =>
      "Rename failed: \{rename_failure_text(locale, failure)}"
    (Spanish, RenameFailure(failure)) =>
      "No se pudo cambiar el nombre: \{rename_failure_text(locale, failure)}"
    (SimplifiedChinese, RenameFailure(failure)) =>
      "重命名失败：\{rename_failure_text(locale, failure)}"
    (TraditionalChinese, RenameFailure(failure)) =>
      "重新命名失敗：\{rename_failure_text(locale, failure)}"
    (Japanese, RenameFailure(failure)) =>
      "名前を変更できませんでした：\{rename_failure_text(locale, failure)}"
    (English, ReviewSelectionUnavailable) =>
      "This review is no longer available. Saved context kept."
    (Spanish, ReviewSelectionUnavailable) =>
      "Esta revisión ya no está disponible. Contexto guardado intacto."
    (SimplifiedChinese, ReviewSelectionUnavailable) =>
      "该审阅已不可用，已保存的上下文不变。"
    (TraditionalChinese, ReviewSelectionUnavailable) =>
      "該審閱已無法使用，已儲存的上下文不變。"
    (Japanese, ReviewSelectionUnavailable) =>
      "このレビューは利用できません。保存済みコンテキストは維持されます。"
    (English, ReviewSelectionMismatch) =>
      "Saved changes no longer match this review or are filtered out. Saved context kept."
    (Spanish, ReviewSelectionMismatch) =>
      "Los cambios guardados no coinciden con la revisión o están filtrados. Contexto guardado intacto."
    (SimplifiedChinese, ReviewSelectionMismatch) =>
      "已保存更改不再匹配当前审阅或已被筛选隐藏，上下文不变。"
    (TraditionalChinese, ReviewSelectionMismatch) =>
      "已儲存變更不再符合目前審閱或已被篩選隱藏，上下文不變。"
    (Japanese, ReviewSelectionMismatch) =>
      "保存済みの変更は現在のレビューと不一致かフィルター対象外です。コンテキストは維持されます。"
    (English, ReviewLoadFailed(detail)) =>
      "Unable to load the current review: \{detail}"
    (Spanish, ReviewLoadFailed(detail)) =>
      "No se pudo cargar la revisión actual: \{detail}"
    (SimplifiedChinese, ReviewLoadFailed(detail)) =>
      "无法加载当前审阅：\{detail}"
    (TraditionalChinese, ReviewLoadFailed(detail)) =>
      "無法載入目前的審閱：\{detail}"
    (Japanese, ReviewLoadFailed(detail)) =>
      "現在のレビューを読み込めません：\{detail}"
    (English, SaveSettings(p0)) => "Saving settings failed: \{p0}"
    (Spanish, SaveSettings(p0)) => "No se pudo guardar la configuración: \{p0}"
    (SimplifiedChinese, SaveSettings(p0)) => "保存设置失败：\{p0}"
    (TraditionalChinese, SaveSettings(p0)) => "儲存設定失敗：\{p0}"
    (Japanese, SaveSettings(p0)) =>
      "設定を保存できませんでした：\{p0}"
    (English, ProjectSwitchDisconnected) =>
      "Connection lost. Reconnect and select the project again."
    (SimplifiedChinese, ProjectSwitchDisconnected) =>
      "连接已断开，请重新连接后再选择项目。"
    (TraditionalChinese, ProjectSwitchDisconnected) =>
      "連線已中斷，請重新連線後再選擇專案。"
    (Japanese, ProjectSwitchDisconnected) =>
      "接続が切れました。再接続後にプロジェクトを選び直してください。"
    (Spanish, ProjectSwitchDisconnected) =>
      "Se perdió la conexión. Vuelve a conectarte y selecciona el proyecto de nuevo."
    (English, ProjectNoLongerListed) =>
      "Could not switch projects. The selected project is no longer listed."
    (SimplifiedChinese, ProjectNoLongerListed) =>
      "无法切换项目，所选项目已不在项目列表中。"
    (TraditionalChinese, ProjectNoLongerListed) =>
      "無法切換專案，所選專案已不在專案清單中。"
    (Japanese, ProjectNoLongerListed) =>
      "選択したプロジェクトが一覧にないため、切り替えられませんでした。"
    (Spanish, ProjectNoLongerListed) =>
      "No se pudo cambiar de proyecto. El proyecto seleccionado ya no aparece en la lista."
    (English, WorkspaceFailure(p0)) => "Workspace error: \{p0}"
    (Spanish, WorkspaceFailure(p0)) => "Error del espacio de trabajo: \{p0}"
    (SimplifiedChinese, WorkspaceFailure(p0)) => "工作区错误：\{p0}"
    (TraditionalChinese, WorkspaceFailure(p0)) => "工作區錯誤：\{p0}"
    (Japanese, WorkspaceFailure(p0)) => "ワークスペースエラー：\{p0}"
    (English, SaveWorkspace(p0, p1)) =>
      "Workspace settings not saved for \{p0}: \{p1}"
    (Spanish, SaveWorkspace(p0, p1)) =>
      "No se guardó la configuración del espacio de trabajo de \{p0}: \{p1}"
    (SimplifiedChinese, SaveWorkspace(p0, p1)) =>
      "未能保存 \{p0} 的工作区设置：\{p1}"
    (TraditionalChinese, SaveWorkspace(p0, p1)) =>
      "未能儲存 \{p0} 的工作區設定：\{p1}"
    (Japanese, SaveWorkspace(p0, p1)) =>
      "\{p0} のワークスペース設定を保存できませんでした：\{p1}"
    (English, ListWorktrees(p0, p1)) =>
      "Worktree list unavailable for \{p0}: \{p1}"
    (Spanish, ListWorktrees(p0, p1)) =>
      "Lista de worktrees no disponible para \{p0}: \{p1}"
    (SimplifiedChinese, ListWorktrees(p0, p1)) =>
      "无法获取 \{p0} 的工作树列表：\{p1}"
    (TraditionalChinese, ListWorktrees(p0, p1)) =>
      "無法獲取 \{p0} 的工作樹列表：\{p1}"
    (Japanese, ListWorktrees(p0, p1)) =>
      "\{p0} のワークツリー一覧を取得できません：\{p1}"
    (English, ArchiveFailure(p0)) => "Archive failed: \{p0}"
    (Spanish, ArchiveFailure(p0)) => "No se pudo archivar: \{p0}"
    (SimplifiedChinese, ArchiveFailure(p0)) => "归档失败：\{p0}"
    (TraditionalChinese, ArchiveFailure(p0)) => "歸檔失敗：\{p0}"
    (Japanese, ArchiveFailure(p0)) =>
      "アーカイブに失敗しました：\{p0}"
    (English, DeleteFailure(p0)) => "Delete failed: \{p0}"
    (Spanish, DeleteFailure(p0)) => "No se pudo eliminar: \{p0}"
    (SimplifiedChinese, DeleteFailure(p0)) => "删除失败：\{p0}"
    (TraditionalChinese, DeleteFailure(p0)) => "刪除失敗：\{p0}"
    (Japanese, DeleteFailure(p0)) => "削除に失敗しました：\{p0}"
    (English, ListSessions(p0)) => "Session list unavailable: \{p0}"
    (Spanish, ListSessions(p0)) => "Lista de sesiones no disponible: \{p0}"
    (SimplifiedChinese, ListSessions(p0)) => "无法获取会话列表：\{p0}"
    (TraditionalChinese, ListSessions(p0)) => "無法獲取會話列表：\{p0}"
    (Japanese, ListSessions(p0)) =>
      "セッション一覧を取得できません：\{p0}"
    (English, AccountDeletionStarted) =>
      "Account deletion started. You have been signed out."
    (Spanish, AccountDeletionStarted) =>
      "Se inició la eliminación de la cuenta. Se cerró tu sesión."
    (SimplifiedChinese, AccountDeletionStarted) =>
      "已开始删除账号，您已退出登录。"
    (TraditionalChinese, AccountDeletionStarted) =>
      "已開始刪除帳號，您已退出登入。"
    (Japanese, AccountDeletionStarted) =>
      "アカウントの削除を開始しました。サインアウトされました。"
    (English, AccountDeletionCleanupWarning(detail)) =>
      "Account deletion started, but local cleanup had an error: \{detail}"
    (Spanish, AccountDeletionCleanupWarning(detail)) =>
      "Se inició la eliminación de la cuenta, pero la limpieza local falló: \{detail}"
    (SimplifiedChinese, AccountDeletionCleanupWarning(detail)) =>
      "已开始删除账号，但本地清理出现错误：\{detail}"
    (TraditionalChinese, AccountDeletionCleanupWarning(detail)) =>
      "已開始刪除帳號，但本機清理發生錯誤：\{detail}"
    (Japanese, AccountDeletionCleanupWarning(detail)) =>
      "アカウントの削除を開始しましたが、ローカルのクリーンアップでエラーが発生しました：\{detail}"
    (English, AccountSignOutCleanupWarning(detail)) =>
      "Your session expired, but local cleanup had an error: \{detail}"
    (Spanish, AccountSignOutCleanupWarning(detail)) =>
      "Tu sesión expiró, pero la limpieza local falló: \{detail}"
    (SimplifiedChinese, AccountSignOutCleanupWarning(detail)) =>
      "登录会话已失效，但本地清理出现错误：\{detail}"
    (TraditionalChinese, AccountSignOutCleanupWarning(detail)) =>
      "登入工作階段已失效，但本機清理發生錯誤：\{detail}"
    (Japanese, AccountSignOutCleanupWarning(detail)) =>
      "セッションの有効期限が切れましたが、ローカルのクリーンアップでエラーが発生しました：\{detail}"
    (_, AccountDeletionFailed(error)) => error.text(locale)
  }
}
