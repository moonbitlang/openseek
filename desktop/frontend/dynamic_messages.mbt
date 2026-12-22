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
  DDeleteIndependentConversation(String)
  DDeleteCloudConversation(String)
  DDeleteCloudProject(String)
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
      "\{p0}\nWorktree \{p1}: archiving deletes the checkout; commits remain for Repair"
    (Spanish, DWorktreeArchiveHint(p0, p1)) =>
      "\{p0}\nWorktree \{p1}: archivar elimina la copia; los commits quedan para Reparar"
    (SimplifiedChinese, DWorktreeArchiveHint(p0, p1)) =>
      "\{p0}\n工作树 \{p1}：归档会移除目录，保留提交供修复"
    (TraditionalChinese, DWorktreeArchiveHint(p0, p1)) =>
      "\{p0}\n工作樹 \{p1}：歸檔會移除目錄，保留提交供修復"
    (Japanese, DWorktreeArchiveHint(p0, p1)) =>
      "\{p0}\nワークツリー \{p1}：アーカイブで削除、コミットは修復用に保持"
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
    (English, DDeleteCloudProject(name)) =>
      "Deleting “\{name}” will stop all running tasks and permanently delete the project, its files, worktrees and all conversations, including archived conversations. This cannot be undone."
    (SimplifiedChinese, DDeleteCloudProject(name)) =>
      "删除“\{name}”会停止所有正在运行的任务，并永久删除项目、文件、工作树和全部对话（包括已归档的对话）。此操作无法撤销。"
    (TraditionalChinese, DDeleteCloudProject(name)) =>
      "刪除「\{name}」將停止所有執行中的工作，並永久刪除專案、檔案、工作樹和所有對話（包括已封存的對話）。此操作無法復原。"
    (Japanese, DDeleteCloudProject(name)) =>
      "「\{name}」の実行中のタスクをすべて停止し、プロジェクト、ファイル、ワークツリー、アーカイブ済みを含むすべての会話を完全に削除します。この操作は取り消せません。"
    (Spanish, DDeleteCloudProject(name)) =>
      "Al eliminar «\{name}» se detendrán todas las tareas en curso y se eliminarán permanentemente el proyecto, sus archivos, los árboles de trabajo y todas las conversaciones, incluidas las archivadas. Esta acción no se puede deshacer."
    (English, DDeleteCloudConversation(p0)) =>
      "Permanently delete “\{p0}”? Published shares remain."
    (Spanish, DDeleteCloudConversation(p0)) =>
      "¿Eliminar «\{p0}» permanentemente? Los enlaces compartidos se conservan."
    (SimplifiedChinese, DDeleteCloudConversation(p0)) =>
      "永久删除“\{p0}”？已发布的分享会保留。"
    (TraditionalChinese, DDeleteCloudConversation(p0)) =>
      "永久刪除“\{p0}”？已發布的分享會保留。"
    (Japanese, DDeleteCloudConversation(p0)) =>
      "「\{p0}」を完全削除しますか？公開済みの共有は残ります。"
    (English, DDeleteIndependentConversation(p0)) =>
      "Permanently delete “\{p0}” and its subagent history? Its files will also be deleted unless another conversation, including an archived one, still uses them."
    (SimplifiedChinese, DDeleteIndependentConversation(p0)) =>
      "永久删除“\{p0}”及子智能体记录？如果没有其他对话（包括已归档对话）共用此目录，目录中的文件也会被永久删除。"
    (TraditionalChinese, DDeleteIndependentConversation(p0)) =>
      "永久刪除「\{p0}」及子代理程式記錄？如果沒有其他對話（包括已封存對話）共用此目錄，目錄中的檔案也會被永久刪除。"
    (Japanese, DDeleteIndependentConversation(p0)) =>
      "「\{p0}」とサブエージェント履歴を完全に削除しますか？アーカイブ済みを含む他の会話がこのフォルダーを使用していない場合、ファイルも完全に削除されます。"
    (Spanish, DDeleteIndependentConversation(p0)) =>
      "¿Eliminar «\{p0}» y su historial de subagentes? Si ninguna otra conversación, incluidas las archivadas, usa esta carpeta, también se eliminarán sus archivos permanentemente."
    (English, DDeleteConversation(p0)) =>
      "Permanently delete “\{p0}” and subagent history? Files and Git branches remain."
    (Spanish, DDeleteConversation(p0)) =>
      "¿Eliminar «\{p0}» y su historial de subagentes? Archivos y ramas de Git se conservan."
    (SimplifiedChinese, DDeleteConversation(p0)) =>
      "永久删除“\{p0}”及子智能体记录？项目文件和 Git 分支保留。"
    (TraditionalChinese, DDeleteConversation(p0)) =>
      "永久刪除“\{p0}”及子代理程式記錄？專案檔案和 Git 分支保留。"
    (Japanese, DDeleteConversation(p0)) =>
      "「\{p0}」とサブエージェント履歴を完全削除しますか？ファイルと Git ブランチは残ります。"
    (English, DDeleteWorktreeConversation(p0, p1)) =>
      "Permanently delete “\{p0}”, subagent history, and worktree \{p1} (including ignored files)? Commits, files, and branches remain."
    (Spanish, DDeleteWorktreeConversation(p0, p1)) =>
      "¿Eliminar «\{p0}», historial y copia \{p1} (con archivos ignorados)? Commits, archivos y ramas se conservan."
    (SimplifiedChinese, DDeleteWorktreeConversation(p0, p1)) =>
      "永久删除“\{p0}”、子智能体记录及工作树 \{p1}（含忽略文件）？提交、文件和分支保留。"
    (TraditionalChinese, DDeleteWorktreeConversation(p0, p1)) =>
      "永久刪除“\{p0}”、子代理程式記錄及工作樹 \{p1}（含忽略檔案）？提交、檔案和分支保留。"
    (Japanese, DDeleteWorktreeConversation(p0, p1)) =>
      "「\{p0}」、サブエージェント履歴、ワークツリー \{p1}（無視ファイル含む）を完全削除しますか？コミット・ファイル・ブランチは残ります。"
    (English, DDeleteDirtyWorktreeConversation(p0, p1, p2)) =>
      "Permanently delete “\{p0}”, subagent history, and worktree \{p1}? Uncommitted, untracked, and ignored files will be lost.\{p2} Commits, files, and branches remain."
    (Spanish, DDeleteDirtyWorktreeConversation(p0, p1, p2)) =>
      "¿Eliminar «\{p0}», historial y copia \{p1}? Se perderán cambios sin confirmar y archivos sin seguimiento o ignorados.\{p2} Commits, archivos y ramas se conservan."
    (SimplifiedChinese, DDeleteDirtyWorktreeConversation(p0, p1, p2)) =>
      "永久删除“\{p0}”、子智能体记录及工作树 \{p1}？未提交、未跟踪和忽略文件将丢失。\{p2} 提交、文件和分支保留。"
    (TraditionalChinese, DDeleteDirtyWorktreeConversation(p0, p1, p2)) =>
      "永久刪除“\{p0}”、子代理程式記錄及工作樹 \{p1}？未提交、未追蹤和忽略檔案將丟失。\{p2} 提交、檔案和分支保留。"
    (Japanese, DDeleteDirtyWorktreeConversation(p0, p1, p2)) =>
      "「\{p0}」、サブエージェント履歴、ワークツリー \{p1} を完全削除しますか？未コミット・未追跡・無視ファイルは失われます。\{p2} コミット・ファイル・ブランチは残ります。"
  }
}
