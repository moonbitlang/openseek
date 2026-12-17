///|
priv enum DynamicMessage {
  DTokens(String)
  DWorktreeArchiveHint(String, String)
  DStorageUnavailable(String)
  DSessionWorkspace(String, String)
  DSession(String)
  DConnecting(String)
  DOffline(String)
  DDeleteConversation(String)
  DDeleteCloudConversation(String)
  DDeleteWorktreeConversation(String, String)
  DDeleteDirtyWorktreeConversation(String, String, String)
}

///|
fn dynamic_text(locale : @i18n.Locale, message : DynamicMessage) -> String {
  match (locale, message) {
    (English, DTokens(p0)) => "\{p0} tokens"
    (Spanish, DTokens(p0)) => "\{p0} tokens"
    (SimplifiedChinese, DTokens(p0)) => "\{p0} 个词元"
    (TraditionalChinese, DTokens(p0)) => "\{p0} 個詞元"
    (Japanese, DTokens(p0)) => "\{p0} トークン"
    (English, DWorktreeArchiveHint(p0, p1)) =>
      "\{p0}\nRuns in worktree \{p1}; archiving removes its checkout but keeps committed work for Repair"
    (Spanish, DWorktreeArchiveHint(p0, p1)) =>
      "\{p0}\nSe ejecuta en el worktree \{p1}; al archivarlo se elimina la copia de trabajo, pero se conservan los commits para la reparación"
    (SimplifiedChinese, DWorktreeArchiveHint(p0, p1)) =>
      "\{p0}\n在工作树 \{p1} 中运行；归档会移除检出目录，但保留已提交的更改以供修复"
    (TraditionalChinese, DWorktreeArchiveHint(p0, p1)) =>
      "\{p0}\n在工作樹 \{p1} 中執行；歸檔會移除檢出目錄，但保留已提交的變更以供修復"
    (Japanese, DWorktreeArchiveHint(p0, p1)) =>
      "\{p0}\nワークツリー \{p1} で実行。アーカイブするとチェックアウトを削除しますが、修復用のコミットは保持されます"
    (English, DStorageUnavailable(p0)) => "Chats storage unavailable: \{p0}"
    (Spanish, DStorageUnavailable(p0)) =>
      "El almacenamiento de conversaciones no está disponible: \{p0}"
    (SimplifiedChinese, DStorageUnavailable(p0)) =>
      "对话存储不可用：\{p0}"
    (TraditionalChinese, DStorageUnavailable(p0)) =>
      "對話儲存不可用：\{p0}"
    (Japanese, DStorageUnavailable(p0)) =>
      "チャットの保存先が利用できません：\{p0}"
    (English, DSessionWorkspace(p0, p1)) => "session \{p0}\nworkspace \{p1}"
    (Spanish, DSessionWorkspace(p0, p1)) =>
      "sesión \{p0}\nespacio de trabajo \{p1}"
    (SimplifiedChinese, DSessionWorkspace(p0, p1)) =>
      "会话 \{p0}\n工作区 \{p1}"
    (TraditionalChinese, DSessionWorkspace(p0, p1)) =>
      "會話 \{p0}\n工作區 \{p1}"
    (Japanese, DSessionWorkspace(p0, p1)) =>
      "セッション \{p0}\nワークスペース \{p1}"
    (English, DSession(p0)) => "session \{p0}"
    (Spanish, DSession(p0)) => "sesión \{p0}"
    (SimplifiedChinese, DSession(p0)) => "会话 \{p0}"
    (TraditionalChinese, DSession(p0)) => "會話 \{p0}"
    (Japanese, DSession(p0)) => "セッション \{p0}"
    (English, DConnecting(p0)) => "Connecting to \{p0}…"
    (Spanish, DConnecting(p0)) => "Conectando con \{p0}…"
    (SimplifiedChinese, DConnecting(p0)) => "正在连接 \{p0}…"
    (TraditionalChinese, DConnecting(p0)) => "正在連線 \{p0}…"
    (Japanese, DConnecting(p0)) => "\{p0} に接続中…"
    (English, DOffline(name)) => "\{name} is offline"
    (Spanish, DOffline(name)) => "\{name} está sin conexión"
    (SimplifiedChinese, DOffline(name)) => "\{name} 已离线"
    (TraditionalChinese, DOffline(name)) => "\{name} 已離線"
    (Japanese, DOffline(name)) => "\{name} はオフラインです"
    (English, DDeleteCloudConversation(p0)) =>
      "“\{p0}” will be permanently deleted. This cannot be undone. Published shares will remain."
    (Spanish, DDeleteCloudConversation(p0)) =>
      "«\{p0}» se eliminará de forma permanente. Esta acción no se puede deshacer. Se conservarán los enlaces compartidos publicados."
    (SimplifiedChinese, DDeleteCloudConversation(p0)) =>
      "“\{p0}”将被永久删除，且无法撤销。已发布的分享将被保留。"
    (TraditionalChinese, DDeleteCloudConversation(p0)) =>
      "“\{p0}”將被永久刪除，且無法復原。已發布的分享將被保留。"
    (Japanese, DDeleteCloudConversation(p0)) =>
      "「\{p0}」は完全に削除され、元に戻せません。公開済みの共有は保持されます。"
    (English, DDeleteConversation(p0)) =>
      "Permanently delete “\{p0}” and its subagent history? Project files and Git branches remain."
    (Spanish, DDeleteConversation(p0)) =>
      "¿Eliminar «\{p0}» y su historial de subagentes? Los archivos y ramas de Git se conservan."
    (SimplifiedChinese, DDeleteConversation(p0)) =>
      "永久删除“\{p0}”及其子智能体记录？项目文件和 Git 分支将保留。"
    (TraditionalChinese, DDeleteConversation(p0)) =>
      "永久刪除“\{p0}”及其子代理程式記錄？專案檔案和 Git 分支將保留。"
    (Japanese, DDeleteConversation(p0)) =>
      "「\{p0}」とサブエージェント履歴を完全に削除しますか？ファイルと Git ブランチは残ります。"
    (English, DDeleteWorktreeConversation(p0, p1)) =>
      "Permanently delete “\{p0}”, its subagent history, and worktree \{p1} (including ignored files)? Commits, project files, and Git branches remain."
    (Spanish, DDeleteWorktreeConversation(p0, p1)) =>
      "¿Eliminar «\{p0}», su historial y la copia \{p1} (con archivos ignorados)? Commits, archivos y ramas se conservan."
    (SimplifiedChinese, DDeleteWorktreeConversation(p0, p1)) =>
      "永久删除“\{p0}”、子智能体记录及工作树 \{p1}（含忽略文件）？提交、项目文件和 Git 分支将保留。"
    (TraditionalChinese, DDeleteWorktreeConversation(p0, p1)) =>
      "永久刪除“\{p0}”、子代理程式記錄及工作樹 \{p1}（含忽略檔案）？提交、專案檔案和 Git 分支將保留。"
    (Japanese, DDeleteWorktreeConversation(p0, p1)) =>
      "「\{p0}」、サブエージェント履歴、ワークツリー \{p1}（無視ファイル含む）を完全削除しますか？コミットやファイル、ブランチは残ります。"
    (English, DDeleteDirtyWorktreeConversation(p0, p1, p2)) =>
      "Permanently delete “\{p0}”, its subagent history, and worktree \{p1}? Uncommitted changes will be lost.\{p2} Untracked and ignored files are also discarded; commits, project files, and Git branches remain."
    (Spanish, DDeleteDirtyWorktreeConversation(p0, p1, p2)) =>
      "¿Eliminar «\{p0}», su historial y la copia \{p1}? Se perderán los cambios sin confirmar.\{p2} También se descartan archivos sin seguimiento o ignorados; commits, archivos y ramas se conservan."
    (SimplifiedChinese, DDeleteDirtyWorktreeConversation(p0, p1, p2)) =>
      "永久删除“\{p0}”、子智能体记录及工作树 \{p1}？未提交更改将丢失。\{p2} 未跟踪和忽略文件也会丢弃；提交、项目文件和分支将保留。"
    (TraditionalChinese, DDeleteDirtyWorktreeConversation(p0, p1, p2)) =>
      "永久刪除“\{p0}”、子代理程式記錄及工作樹 \{p1}？未提交更改將丟失。\{p2} 未追蹤和忽略檔案也會丟棄；提交、專案檔案和分支將保留。"
    (Japanese, DDeleteDirtyWorktreeConversation(p0, p1, p2)) =>
      "「\{p0}」、サブエージェント履歴、ワークツリー \{p1} を完全削除しますか？未コミットの変更は失われます。\{p2} 未追跡・無視ファイルも削除されます（コミットやブランチは残ります）。"
  }
}
