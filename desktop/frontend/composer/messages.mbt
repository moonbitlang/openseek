// Feature-owned UI messages; both locales are exhaustive.

///|
priv enum UiMessage {
  CommandsLabel
  SkillsLabel
  SymbolsLabel
  FilesLabel
  SearchingLabel
  NoFiles
  NoSymbols
  EditingGoal
  CancelGoalEditing
  ClearingGoal
  WaitingEngine
  EditGoal
  EditLabel
  ClearGoal
  SetGoal
  SendLabel
  StopLabel
  SteerTask
  QueueNextTurn
  SaveQueued
  AttachHint
  AttachImages
  ReadingImages
  SubmittingFeedback
  FeedbackSubmittedLabel
  FeedbackNeedsSignIn
  FeedbackLoginLabel
  UploadAttachment
  UploadAttachmentQuestion
  CancelAttachment
  PreparingAttachment
  SteerPlaceholder
  QueuePlaceholder
  ThisMessage
  SteerNowLabel
  QueueNextLabel
  FollowupHint
  FollowupAction
  ModelLabel
  ReasoningEffort
  LocalLabel
  WorktreeLabel
  LocalHint
  WorktreeHint
  BoundWorktreeHint
  MissingWorktreeHint
  RebuildWorktreeHint
  RebuildLabel
  SendingLabel
  RefuseHint
  DenyLabel
  AllowOnceHint
  AllowOnce
  ConfigureEndpoint
  SetupLabel
  SteerLabel
  QueuedLabel
  QueuedResume
  EditingLabel
  DeleteLabel
  CompactionQueued
  CompactingContext
  ContextYieldHint
  ContextYieldContinueHint
  ContinueLabel
  WaitingPlacement
  RetryWorktreeList
  RetryLabel
  RequestApproval
  AutoReviewLabel
  ApprovalMode
  RequestApprovalDescription
  AutoReviewDescription
  AlwaysApproveLabel
  AlwaysApproveDescription
  ApprovalLocked
  KeepWorking
  DiscardAndArchive
  RemoveLabel
  RemoveImage
  RemovePrefix
  CancelLabel
  NoChecks
  OneFile
  BranchLabel
  CreatePullRequest
  OpenExternalBrowser
  NotCounted
  NoChanges
  ChangesLabel
  ShellModeLabel
  HistoryLabel
  ShellModeHint
  ShellRunning
  ShellShowTerminal
  ShellShowTerminalHint
  MoonBit365PrivacyNoticeText
  SwitchProviderLabel
  SwitchProviderHint
  GotItLabel
  DismissPrivacyNoticeHint
}

///|
fn ui(locale : @i18n.Locale, message : UiMessage) -> String {
  match (locale, message) {
    (English, CommandsLabel) => "Commands"
    (Spanish, CommandsLabel) => "Comandos"
    (SimplifiedChinese, CommandsLabel) => "命令"
    (TraditionalChinese, CommandsLabel) => "命令"
    (Japanese, CommandsLabel) => "コマンド"
    (English, SkillsLabel) => "Skills"
    (Spanish, SkillsLabel) => "Habilidades"
    (SimplifiedChinese, SkillsLabel) => "技能"
    (TraditionalChinese, SkillsLabel) => "技能"
    (Japanese, SkillsLabel) => "スキル"
    (English, SymbolsLabel) => "Symbols"
    (Spanish, SymbolsLabel) => "Símbolos"
    (SimplifiedChinese, SymbolsLabel) => "符号"
    (TraditionalChinese, SymbolsLabel) => "符號"
    (Japanese, SymbolsLabel) => "シンボル"
    (English, FilesLabel) => "Files"
    (Spanish, FilesLabel) => "Archivos"
    (SimplifiedChinese, FilesLabel) => "文件"
    (TraditionalChinese, FilesLabel) => "檔案"
    (Japanese, FilesLabel) => "ファイル"
    (English, SearchingLabel) => "Searching…"
    (Spanish, SearchingLabel) => "Buscando…"
    (SimplifiedChinese, SearchingLabel) => "正在搜索…"
    (TraditionalChinese, SearchingLabel) => "正在搜尋…"
    (Japanese, SearchingLabel) => "検索中…"
    (English, NoFiles) => "No files"
    (Spanish, NoFiles) => "No hay archivos"
    (SimplifiedChinese, NoFiles) => "没有文件"
    (TraditionalChinese, NoFiles) => "沒有檔案"
    (Japanese, NoFiles) => "ファイルなし"
    (English, NoSymbols) => "No symbols"
    (Spanish, NoSymbols) => "No hay símbolos"
    (SimplifiedChinese, NoSymbols) => "没有符号"
    (TraditionalChinese, NoSymbols) => "沒有符號"
    (Japanese, NoSymbols) => "シンボルなし"
    (English, EditingGoal) =>
      "You're editing this conversation's standing goal."
    (Spanish, EditingGoal) =>
      "Estás editando el objetivo permanente de esta conversación."
    (SimplifiedChinese, EditingGoal) =>
      "正在编辑此对话的长期目标。"
    (TraditionalChinese, EditingGoal) =>
      "正在編輯此對話的長期目標。"
    (Japanese, EditingGoal) =>
      "このチャットの継続的な目標を編集中です。"
    (English, CancelGoalEditing) => "Cancel goal editing (Esc)"
    (Spanish, CancelGoalEditing) => "Cancelar edición (Esc)"
    (SimplifiedChinese, CancelGoalEditing) => "取消编辑目标（Esc）"
    (TraditionalChinese, CancelGoalEditing) => "取消編輯目標（Esc）"
    (Japanese, CancelGoalEditing) =>
      "目標の編集をキャンセル（Esc）"
    (English, ClearingGoal) => "Clearing goal…"
    (Spanish, ClearingGoal) => "Borrando objetivo…"
    (SimplifiedChinese, ClearingGoal) => "正在清除目标…"
    (TraditionalChinese, ClearingGoal) => "正在清除目標…"
    (Japanese, ClearingGoal) => "目標を解除中…"
    (English, WaitingEngine) => "Waiting for the engine to record it"
    (Spanish, WaitingEngine) => "Esperando a que el motor lo registre"
    (SimplifiedChinese, WaitingEngine) => "正在等待引擎保存"
    (TraditionalChinese, WaitingEngine) => "正在等待引擎儲存"
    (Japanese, WaitingEngine) => "エンジンによる保存を待機中"
    (English, EditGoal) => "Edit the standing goal"
    (Spanish, EditGoal) => "Editar el objetivo permanente"
    (SimplifiedChinese, EditGoal) => "编辑长期目标"
    (TraditionalChinese, EditGoal) => "編輯長期目標"
    (Japanese, EditGoal) => "継続的な目標を編集"
    (English, EditLabel) => "Edit"
    (Spanish, EditLabel) => "Editar"
    (SimplifiedChinese, EditLabel) => "编辑"
    (TraditionalChinese, EditLabel) => "編輯"
    (Japanese, EditLabel) => "編集"
    (English, ClearGoal) => "Clear the standing goal"
    (Spanish, ClearGoal) => "Borrar el objetivo permanente"
    (SimplifiedChinese, ClearGoal) => "清除长期目标"
    (TraditionalChinese, ClearGoal) => "清除長期目標"
    (Japanese, ClearGoal) => "継続的な目標を解除"
    (English, SetGoal) => "Set the standing goal (Enter)"
    (Spanish, SetGoal) => "Establecer el objetivo permanente (Enter)"
    (SimplifiedChinese, SetGoal) => "设置长期目标（Enter）"
    (TraditionalChinese, SetGoal) => "設定長期目標（Enter）"
    (Japanese, SetGoal) => "継続的な目標を設定（Enter）"
    (English, SendLabel) => "Send"
    (Spanish, SendLabel) => "Enviar"
    (SimplifiedChinese, SendLabel) => "发送"
    (TraditionalChinese, SendLabel) => "傳送"
    (Japanese, SendLabel) => "送信"
    (English, StopLabel) => "Stop"
    (Spanish, StopLabel) => "Detener"
    (SimplifiedChinese, StopLabel) => "停止"
    (TraditionalChinese, StopLabel) => "停止"
    (Japanese, StopLabel) => "停止"
    (English, SteerTask) => "Steer the running task"
    (Spanish, SteerTask) => "Orientar la tarea en curso"
    (SimplifiedChinese, SteerTask) => "引导正在运行的任务"
    (TraditionalChinese, SteerTask) => "引導正在執行的任務"
    (Japanese, SteerTask) => "実行中のタスクに指示"
    (English, QueueNextTurn) => "Queue for the next turn"
    (Spanish, QueueNextTurn) => "Añadir a la cola para el siguiente turno"
    (SimplifiedChinese, QueueNextTurn) => "排队等待下一轮"
    (TraditionalChinese, QueueNextTurn) => "排隊等待下一輪"
    (Japanese, QueueNextTurn) => "次のターンに追加"
    (English, SaveQueued) => "Save queued message"
    (Spanish, SaveQueued) => "Guardar mensaje en cola"
    (SimplifiedChinese, SaveQueued) => "保存排队消息"
    (TraditionalChinese, SaveQueued) => "儲存排隊訊息"
    (Japanese, SaveQueued) => "待機中のメッセージを保存"
    (English, AttachHint) => "Attach files (20 MiB per file)"
    (Spanish, AttachHint) => "Adjuntar archivos (20 MiB por archivo)"
    (SimplifiedChinese, AttachHint) =>
      "添加文件附件（每个文件最多 20 MiB）"
    (TraditionalChinese, AttachHint) =>
      "新增檔案附件（每個檔案最多 20 MiB）"
    (Japanese, AttachHint) =>
      "ファイルを添付（1 ファイル最大 20 MiB）"
    (English, AttachImages) => "Attach files"
    (Spanish, AttachImages) => "Adjuntar archivos"
    (SimplifiedChinese, AttachImages) => "添加附件"
    (TraditionalChinese, AttachImages) => "新增附件"
    (Japanese, AttachImages) => "ファイルを添付"
    (English, FeedbackNeedsSignIn) => "Sign in to submit feedback."
    (English, FeedbackLoginLabel) => "Sign in"
    (English, SubmittingFeedback) => "Submitting feedback…"
    (English, FeedbackSubmittedLabel) => "Feedback submitted"
    (English, ReadingImages) => "Reading attachments…"
    (English, PreparingAttachment) => "Preparing attachment…"
    (English, CancelAttachment) => "Cancel"
    (English, UploadAttachmentQuestion) =>
      "Upload to this workspace? Original file stays untouched."
    (English, UploadAttachment) => "Upload to workspace"
    (Spanish, FeedbackNeedsSignIn) => "Inicia sesión para enviar comentarios."
    (Spanish, FeedbackLoginLabel) => "Iniciar sesión"
    (Spanish, SubmittingFeedback) => "Enviando comentarios…"
    (Spanish, FeedbackSubmittedLabel) => "Comentarios enviados"
    (Spanish, ReadingImages) => "Leyendo archivos adjuntos…"
    (Spanish, PreparingAttachment) => "Preparando archivo adjunto…"
    (Spanish, CancelAttachment) => "Cancelar"
    (Spanish, UploadAttachmentQuestion) =>
      "¿Subir a este espacio de trabajo? El original se conserva."
    (Spanish, UploadAttachment) => "Subir al espacio de trabajo"
    (SimplifiedChinese, FeedbackNeedsSignIn) =>
      "请先登录，再提交反馈。"
    (SimplifiedChinese, FeedbackLoginLabel) => "登录"
    (SimplifiedChinese, SubmittingFeedback) => "正在提交反馈…"
    (SimplifiedChinese, FeedbackSubmittedLabel) => "反馈已提交"
    (SimplifiedChinese, ReadingImages) => "正在读取附件…"
    (SimplifiedChinese, PreparingAttachment) => "正在准备附件…"
    (SimplifiedChinese, CancelAttachment) => "取消"
    (SimplifiedChinese, UploadAttachmentQuestion) =>
      "上传到当前工作区？原文件不变。"
    (SimplifiedChinese, UploadAttachment) => "上传到工作区"
    (TraditionalChinese, FeedbackNeedsSignIn) =>
      "請先登入，再提交意見回饋。"
    (TraditionalChinese, FeedbackLoginLabel) => "登入"
    (TraditionalChinese, SubmittingFeedback) => "正在提交意見回饋…"
    (TraditionalChinese, FeedbackSubmittedLabel) => "意見回饋已提交"
    (TraditionalChinese, ReadingImages) => "正在讀取附件…"
    (TraditionalChinese, PreparingAttachment) => "正在準備附件…"
    (TraditionalChinese, CancelAttachment) => "取消"
    (TraditionalChinese, UploadAttachmentQuestion) =>
      "上傳到目前工作區？原檔案不變。"
    (TraditionalChinese, UploadAttachment) => "上傳到工作區"
    (Japanese, FeedbackNeedsSignIn) =>
      "フィードバックを送信するにはログインしてください。"
    (Japanese, FeedbackLoginLabel) => "ログイン"
    (Japanese, SubmittingFeedback) => "フィードバックを送信中…"
    (Japanese, FeedbackSubmittedLabel) =>
      "フィードバックを送信しました"
    (Japanese, ReadingImages) => "添付ファイルを読み込み中…"
    (Japanese, PreparingAttachment) => "添付ファイルを準備中…"
    (Japanese, CancelAttachment) => "キャンセル"
    (Japanese, UploadAttachmentQuestion) =>
      "現在のワークスペースにアップロードしますか？元ファイルは残ります。"
    (Japanese, UploadAttachment) => "ワークスペースにアップロード"
    (English, SteerPlaceholder) => "Steer the running task."
    (Spanish, SteerPlaceholder) => "Orientar la tarea en curso."
    (SimplifiedChinese, SteerPlaceholder) => "引导正在运行的任务。"
    (TraditionalChinese, SteerPlaceholder) => "引導正在執行的任務。"
    (Japanese, SteerPlaceholder) => "実行中のタスクに指示を追加。"
    (English, QueuePlaceholder) => "Queue a follow-up for the next turn."
    (Spanish, QueuePlaceholder) =>
      "Añadir un mensaje a la cola para el siguiente turno."
    (SimplifiedChinese, QueuePlaceholder) =>
      "为下一轮任务添加后续消息。"
    (TraditionalChinese, QueuePlaceholder) =>
      "為下一輪任務新增後續訊息。"
    (Japanese, QueuePlaceholder) =>
      "次のターンへの追加メッセージを入力。"
    (English, ThisMessage) => "This message"
    (Spanish, ThisMessage) => "Este mensaje"
    (SimplifiedChinese, ThisMessage) => "此条消息"
    (TraditionalChinese, ThisMessage) => "此條訊息"
    (Japanese, ThisMessage) => "このメッセージ"
    (English, SteerNowLabel) => "Steer now"
    (Spanish, SteerNowLabel) => "Orientar ahora"
    (SimplifiedChinese, SteerNowLabel) => "立即引导"
    (TraditionalChinese, SteerNowLabel) => "立即引導"
    (Japanese, SteerNowLabel) => "今すぐ指示"
    (English, QueueNextLabel) => "Queue next"
    (Spanish, QueueNextLabel) => "Añadir a la cola"
    (SimplifiedChinese, QueueNextLabel) => "排队等待"
    (TraditionalChinese, QueueNextLabel) => "排隊等待"
    (Japanese, QueueNextLabel) => "キューに追加"
    (English, FollowupHint) => "Send this message now or after the current turn"
    (Spanish, FollowupHint) =>
      "Enviar este mensaje ahora o después del turno actual"
    (SimplifiedChinese, FollowupHint) =>
      "立即发送此消息或等待当前轮结束"
    (TraditionalChinese, FollowupHint) =>
      "立即傳送此訊息或等待當前輪結束"
    (Japanese, FollowupHint) =>
      "今すぐ送信するか現在のターンが終わるまで待機"
    (English, FollowupAction) => "Follow-up action"
    (Spanish, FollowupAction) => "Acción de seguimiento"
    (SimplifiedChinese, FollowupAction) => "后续消息操作"
    (TraditionalChinese, FollowupAction) => "後續訊息操作"
    (Japanese, FollowupAction) => "追加メッセージの操作"
    (English, ModelLabel) => "Model"
    (Spanish, ModelLabel) => "Modelo"
    (SimplifiedChinese, ModelLabel) => "模型"
    (TraditionalChinese, ModelLabel) => "模型"
    (Japanese, ModelLabel) => "モデル"
    (English, ReasoningEffort) => "Reasoning effort"
    (Spanish, ReasoningEffort) => "Esfuerzo de razonamiento"
    (SimplifiedChinese, ReasoningEffort) => "推理强度"
    (TraditionalChinese, ReasoningEffort) => "推理強度"
    (Japanese, ReasoningEffort) => "推論の強度"
    (English, LocalLabel) => "Local"
    (Spanish, LocalLabel) => "Local"
    (SimplifiedChinese, LocalLabel) => "本地"
    (TraditionalChinese, LocalLabel) => "本地"
    (Japanese, LocalLabel) => "ローカル"
    (English, WorktreeLabel) => "Worktree"
    (Spanish, WorktreeLabel) => "Worktree"
    (SimplifiedChinese, WorktreeLabel) => "工作树"
    (TraditionalChinese, WorktreeLabel) => "工作樹"
    (Japanese, WorktreeLabel) => "ワークツリー"
    (English, LocalHint) => "Runs in workspace — click to use a new worktree"
    (Spanish, LocalHint) =>
      "En el espacio de trabajo; clic para usar nuevo worktree"
    (SimplifiedChinese, LocalHint) =>
      "在当前工作区运行（点击切至新工作树）"
    (TraditionalChinese, LocalHint) =>
      "在當前工作區執行（點選切至新工作樹）"
    (Japanese, LocalHint) =>
      "ワークスペースで実行（クリックで新ワークツリーへ）"
    (English, BoundWorktreeHint) => "This chat runs in a worktree"
    (Spanish, BoundWorktreeHint) =>
      "Esta conversación se ejecuta en un worktree"
    (SimplifiedChinese, BoundWorktreeHint) => "此对话在工作树中运行"
    (TraditionalChinese, BoundWorktreeHint) => "此對話在工作樹中執行"
    (Japanese, BoundWorktreeHint) =>
      "このチャットはワークツリーで実行されます"
    (English, MissingWorktreeHint) =>
      "The worktree is missing. Restore the last saved commit to continue."
    (Spanish, MissingWorktreeHint) =>
      "Falta el worktree. Restaura el último commit guardado para continuar."
    (SimplifiedChinese, MissingWorktreeHint) =>
      "工作树缺少检出目录，恢复上次保存的提交后可继续。"
    (TraditionalChinese, MissingWorktreeHint) =>
      "工作樹缺少檢出目錄，恢復上次儲存的提交後可繼續。"
    (Japanese, MissingWorktreeHint) =>
      "ワークツリーがありません。最後に保存したコミットを復元すると続行できます。"
    (English, RebuildWorktreeHint) =>
      "Restore the last saved commit in this worktree"
    (Spanish, RebuildWorktreeHint) =>
      "Restaurar el último commit guardado en este worktree"
    (SimplifiedChinese, RebuildWorktreeHint) =>
      "将上次保存的提交恢复到此工作树"
    (TraditionalChinese, RebuildWorktreeHint) =>
      "將上次儲存的提交恢復到此工作樹"
    (Japanese, RebuildWorktreeHint) =>
      "最後に保存したコミットをこのワークツリーに復元"
    (English, WorktreeHint) =>
      "Creates and runs in a git worktree — click for local"
    (Spanish, WorktreeHint) => "Crea y usa un worktree de Git; clic para local"
    (SimplifiedChinese, WorktreeHint) =>
      "新建 Git 工作树并运行（点击切回本地）"
    (TraditionalChinese, WorktreeHint) =>
      "新建 Git 工作樹並執行（點選切回本地）"
    (Japanese, WorktreeHint) =>
      "Git ワークツリーを作成して実行（クリックでローカルへ）"
    (English, RebuildLabel) => "Rebuild it"
    (Spanish, RebuildLabel) => "Reconstruir"
    (SimplifiedChinese, RebuildLabel) => "重建"
    (TraditionalChinese, RebuildLabel) => "重建"
    (Japanese, RebuildLabel) => "再作成"
    (English, SendingLabel) => "Sending…"
    (Spanish, SendingLabel) => "Enviando…"
    (SimplifiedChinese, SendingLabel) => "正在发送…"
    (TraditionalChinese, SendingLabel) => "正在傳送…"
    (Japanese, SendingLabel) => "送信中…"
    (English, RefuseHint) => "Deny request and continue inside sandbox"
    (Spanish, RefuseHint) => "Denegar y seguir en el entorno aislado"
    (SimplifiedChinese, RefuseHint) => "拒绝请求并在沙盒中继续"
    (TraditionalChinese, RefuseHint) => "拒絕請求並在沙盒中繼續"
    (Japanese, RefuseHint) =>
      "要求を拒否し、サンドボックス内で続行"
    (English, DenyLabel) => "Deny"
    (Spanish, DenyLabel) => "Denegar"
    (SimplifiedChinese, DenyLabel) => "拒绝"
    (TraditionalChinese, DenyLabel) => "拒絕"
    (Japanese, DenyLabel) => "拒否"
    (English, AllowOnceHint) => "Allow this run only"
    (Spanish, AllowOnceHint) => "Permitir solo esta vez"
    (SimplifiedChinese, AllowOnceHint) => "仅允许本次运行"
    (TraditionalChinese, AllowOnceHint) => "僅允許本次執行"
    (Japanese, AllowOnceHint) => "今回の実行のみ許可"
    (English, AllowOnce) => "Allow once"
    (Spanish, AllowOnce) => "Permitir una vez"
    (SimplifiedChinese, AllowOnce) => "允许一次"
    (TraditionalChinese, AllowOnce) => "允許一次"
    (Japanese, AllowOnce) => "今回のみ許可"
    (English, ConfigureEndpoint) => "Configure the API endpoint"
    (Spanish, ConfigureEndpoint) => "Configurar el endpoint de la API"
    (SimplifiedChinese, ConfigureEndpoint) => "配置 API 端点"
    (TraditionalChinese, ConfigureEndpoint) => "配置 API 端點"
    (Japanese, ConfigureEndpoint) => "API エンドポイントを設定"
    (English, SetupLabel) => "Set up"
    (Spanish, SetupLabel) => "Configurar"
    (SimplifiedChinese, SetupLabel) => "设置"
    (TraditionalChinese, SetupLabel) => "設定"
    (Japanese, SetupLabel) => "設定"
    (English, SteerLabel) => "Steer"
    (Spanish, SteerLabel) => "Orientar"
    (SimplifiedChinese, SteerLabel) => "引导"
    (TraditionalChinese, SteerLabel) => "引導"
    (Japanese, SteerLabel) => "指示"
    (English, QueuedLabel) => "Queued"
    (Spanish, QueuedLabel) => "En cola"
    (SimplifiedChinese, QueuedLabel) => "已排队"
    (TraditionalChinese, QueuedLabel) => "已排隊"
    (Japanese, QueuedLabel) => "待機中"
    (English, QueuedResume) => "Queued for resume"
    (Spanish, QueuedResume) => "En cola para reanudar"
    (SimplifiedChinese, QueuedResume) => "已排队等待恢复"
    (TraditionalChinese, QueuedResume) => "已排隊等待恢復"
    (Japanese, QueuedResume) => "再開待ち"
    (English, EditingLabel) => "Editing"
    (Spanish, EditingLabel) => "Editando"
    (SimplifiedChinese, EditingLabel) => "编辑中"
    (TraditionalChinese, EditingLabel) => "編輯中"
    (Japanese, EditingLabel) => "編集中"
    (English, DeleteLabel) => "Delete"
    (Spanish, DeleteLabel) => "Eliminar"
    (SimplifiedChinese, DeleteLabel) => "删除"
    (TraditionalChinese, DeleteLabel) => "刪除"
    (Japanese, DeleteLabel) => "削除"
    (English, CompactionQueued) =>
      "Compaction queued — starts when the current turn ends"
    (Spanish, CompactionQueued) =>
      "Compactación en cola; comenzará cuando termine el turno actual"
    (SimplifiedChinese, CompactionQueued) =>
      "压缩已排队，将在当前轮结束后开始"
    (TraditionalChinese, CompactionQueued) =>
      "壓縮已排隊，將在當前輪結束後開始"
    (Japanese, CompactionQueued) =>
      "圧縮は現在のターン終了後に開始されます"
    (English, CompactingContext) => "Compacting context…"
    (Spanish, CompactingContext) => "Compactando contexto…"
    (SimplifiedChinese, CompactingContext) => "正在压缩上下文…"
    (TraditionalChinese, CompactingContext) => "正在壓縮上下文…"
    (Japanese, CompactingContext) => "コンテキストを圧縮中…"
    (English, ContextYieldHint) =>
      "Context full — next turn resumes from summary"
    (Spanish, ContextYieldHint) =>
      "Contexto lleno: el siguiente turno sigue desde el resumen"
    (SimplifiedChinese, ContextYieldHint) =>
      "上下文已满，下轮将从摘要继续"
    (TraditionalChinese, ContextYieldHint) =>
      "上下文已滿，下輪將從摘要繼續"
    (Japanese, ContextYieldHint) =>
      "コンテキスト上限です。次のターンは要約から続行します"
    (English, ContextYieldContinueHint) =>
      "Send the continuation prompt as a new turn"
    (Spanish, ContextYieldContinueHint) =>
      "Enviar el mensaje de continuación como un turno nuevo"
    (SimplifiedChinese, ContextYieldContinueHint) =>
      "作为新一轮发送继续指令"
    (TraditionalChinese, ContextYieldContinueHint) =>
      "作為新一輪傳送繼續指令"
    (Japanese, ContextYieldContinueHint) =>
      "継続のプロンプトを新しいターンとして送信"
    (English, ContinueLabel) => "Continue"
    (Spanish, ContinueLabel) => "Continuar"
    (SimplifiedChinese, ContinueLabel) => "继续"
    (TraditionalChinese, ContinueLabel) => "繼續"
    (Japanese, ContinueLabel) => "続ける"
    (English, WaitingPlacement) => "Waiting for workspace placement…"
    (Spanish, WaitingPlacement) =>
      "Esperando la ubicación del espacio de trabajo…"
    (SimplifiedChinese, WaitingPlacement) => "正在等待工作区就绪…"
    (TraditionalChinese, WaitingPlacement) => "正在等待工作區就緒…"
    (Japanese, WaitingPlacement) =>
      "ワークスペースの準備を待機中…"
    (English, RetryWorktreeList) => "Reload worktree list"
    (Spanish, RetryWorktreeList) => "Recargar lista de worktrees"
    (SimplifiedChinese, RetryWorktreeList) => "重新加载工作树列表"
    (TraditionalChinese, RetryWorktreeList) => "重新載入工作樹列表"
    (Japanese, RetryWorktreeList) =>
      "ワークツリー一覧を再読み込み"
    (English, RetryLabel) => "Retry"
    (Spanish, RetryLabel) => "Reintentar"
    (SimplifiedChinese, RetryLabel) => "重试"
    (TraditionalChinese, RetryLabel) => "重試"
    (Japanese, RetryLabel) => "再試行"
    (English, RequestApproval) => "Request approval"
    (Spanish, RequestApproval) => "Solicitar aprobación"
    (SimplifiedChinese, RequestApproval) => "请求批准"
    (TraditionalChinese, RequestApproval) => "請求批准"
    (Japanese, RequestApproval) => "承認を要求"
    (English, AutoReviewLabel) => "Auto-review"
    (Spanish, AutoReviewLabel) => "Revisión automática"
    (SimplifiedChinese, AutoReviewLabel) => "自动审批"
    (TraditionalChinese, AutoReviewLabel) => "自動審批"
    (Japanese, AutoReviewLabel) => "自動レビュー"
    (English, ApprovalMode) => "Approval mode"
    (Spanish, ApprovalMode) => "Modo de aprobación"
    (SimplifiedChinese, ApprovalMode) => "审批模式"
    (TraditionalChinese, ApprovalMode) => "審批模式"
    (Japanese, ApprovalMode) => "承認モード"
    (English, RequestApprovalDescription) => "Confirm every request"
    (Spanish, RequestApprovalDescription) => "Confirmar cada solicitud"
    (SimplifiedChinese, RequestApprovalDescription) =>
      "每次请求均需确认"
    (TraditionalChinese, RequestApprovalDescription) =>
      "每次請求均需確認"
    (Japanese, RequestApprovalDescription) => "リクエストを毎回確認"
    (English, AutoReviewDescription) => "Auto-review and ask when unclear"
    (Spanish, AutoReviewDescription) =>
      "Revisar automáticamente y confirmar si hay dudas"
    (SimplifiedChinese, AutoReviewDescription) =>
      "自动审核，存疑时确认"
    (TraditionalChinese, AutoReviewDescription) =>
      "自動審核，存疑時確認"
    (Japanese, AutoReviewDescription) =>
      "自動審査し、不明時のみ確認"
    (English, AlwaysApproveLabel) => "Always approve"
    (Spanish, AlwaysApproveLabel) => "Aprobar siempre"
    (SimplifiedChinese, AlwaysApproveLabel) => "始终批准"
    (TraditionalChinese, AlwaysApproveLabel) => "一律核准"
    (Japanese, AlwaysApproveLabel) => "常に許可"
    (English, AlwaysApproveDescription) => "Auto-approve tool requests"
    (Spanish, AlwaysApproveDescription) =>
      "Aprobar automáticamente permisos de herramientas"
    (SimplifiedChinese, AlwaysApproveDescription) => "自动批准工具请求"
    (TraditionalChinese, AlwaysApproveDescription) => "自動核准工具請求"
    (Japanese, AlwaysApproveDescription) => "ツール権限を自動許可"
    (English, ApprovalLocked) => "Can't change approval mode while running"
    (Spanish, ApprovalLocked) =>
      "No se puede cambiar el modo de aprobación en ejecución"
    (SimplifiedChinese, ApprovalLocked) => "运行中无法更改审批模式"
    (TraditionalChinese, ApprovalLocked) => "執行中無法更改審批模式"
    (Japanese, ApprovalLocked) =>
      "実行中は承認モードを変更できません"
    (English, KeepWorking) => "Keep working"
    (Spanish, KeepWorking) => "Seguir trabajando"
    (SimplifiedChinese, KeepWorking) => "继续工作"
    (TraditionalChinese, KeepWorking) => "繼續工作"
    (Japanese, KeepWorking) => "作業を続行"
    (English, DiscardAndArchive) => "Discard local changes and archive"
    (Spanish, DiscardAndArchive) => "Descartar cambios locales y archivar"
    (SimplifiedChinese, DiscardAndArchive) => "丢弃本地更改并归档"
    (TraditionalChinese, DiscardAndArchive) => "丟棄本地更改並歸檔"
    (Japanese, DiscardAndArchive) =>
      "ローカルの変更を破棄してアーカイブ"
    (English, RemoveLabel) => "Remove"
    (Spanish, RemoveLabel) => "Quitar"
    (SimplifiedChinese, RemoveLabel) => "移除"
    (TraditionalChinese, RemoveLabel) => "移除"
    (Japanese, RemoveLabel) => "削除"
    (English, RemoveImage) => "Remove image"
    (Spanish, RemoveImage) => "Quitar imagen"
    (SimplifiedChinese, RemoveImage) => "移除图片"
    (TraditionalChinese, RemoveImage) => "移除圖片"
    (Japanese, RemoveImage) => "画像を削除"
    (English, RemovePrefix) => "Remove "
    (Spanish, RemovePrefix) => "Quitar "
    (SimplifiedChinese, RemovePrefix) => "移除 "
    (TraditionalChinese, RemovePrefix) => "移除 "
    (Japanese, RemovePrefix) => "削除："
    (English, CancelLabel) => "Cancel"
    (Spanish, CancelLabel) => "Cancelar"
    (SimplifiedChinese, CancelLabel) => "取消"
    (TraditionalChinese, CancelLabel) => "取消"
    (Japanese, CancelLabel) => "キャンセル"
    (English, NoChecks) => "no checks"
    (Spanish, NoChecks) => "ninguna comprobación"
    (SimplifiedChinese, NoChecks) => "没有检查"
    (TraditionalChinese, NoChecks) => "沒有檢查"
    (Japanese, NoChecks) => "チェックなし"
    (English, OneFile) => "1 file"
    (Spanish, OneFile) => "1 archivo"
    (SimplifiedChinese, OneFile) => "1 个文件"
    (TraditionalChinese, OneFile) => "1 個檔案"
    (Japanese, OneFile) => "1 ファイル"
    (English, BranchLabel) => "Branch"
    (Spanish, BranchLabel) => "Rama"
    (SimplifiedChinese, BranchLabel) => "分支"
    (TraditionalChinese, BranchLabel) => "分支"
    (Japanese, BranchLabel) => "ブランチ"
    (English, CreatePullRequest) => "Create pull request"
    (Spanish, CreatePullRequest) => "Crear solicitud de cambios"
    (SimplifiedChinese, CreatePullRequest) => "创建拉取请求"
    (TraditionalChinese, CreatePullRequest) => "建立拉取請求"
    (Japanese, CreatePullRequest) => "プルリクエストを作成"
    (English, NotCounted) => "Not counted"
    (Spanish, NotCounted) => "Sin contar"
    (SimplifiedChinese, NotCounted) => "未统计"
    (TraditionalChinese, NotCounted) => "未統計"
    (Japanese, NotCounted) => "未集計"
    (English, NoChanges) => "No changes"
    (Spanish, NoChanges) => "Sin cambios"
    (SimplifiedChinese, NoChanges) => "没有更改"
    (TraditionalChinese, NoChanges) => "沒有更改"
    (Japanese, NoChanges) => "変更なし"
    (English, ChangesLabel) => "Changes"
    (Spanish, ChangesLabel) => "Cambios"
    (SimplifiedChinese, ChangesLabel) => "更改"
    (TraditionalChinese, ChangesLabel) => "更改"
    (Japanese, ChangesLabel) => "変更"
    (_, ShellModeLabel) => "shell"
    (English, HistoryLabel) => "History"
    (Spanish, HistoryLabel) => "Historial"
    (SimplifiedChinese, HistoryLabel) => "历史"
    (TraditionalChinese, HistoryLabel) => "歷史"
    (Japanese, HistoryLabel) => "履歴"
    (English, ShellModeHint) =>
      "Shell mode: Enter runs in terminal and sends output. Delete ! to exit."
    (Spanish, ShellModeHint) =>
      "Modo shell: Intro ejecuta en terminal y envía salida. Borra ! para salir."
    (SimplifiedChinese, ShellModeHint) =>
      "Shell 模式：Enter 在终端运行并发送输出，删 ! 退出。"
    (TraditionalChinese, ShellModeHint) =>
      "Shell 模式：Enter 在終端機執行並傳送輸出，刪 ! 退出。"
    (Japanese, ShellModeHint) =>
      "シェル：Enter で実行し出力を送信（! を消して終了）"
    (English, ShellRunning) => "Running…"
    (Spanish, ShellRunning) => "Ejecutando…"
    (SimplifiedChinese, ShellRunning) => "运行中…"
    (TraditionalChinese, ShellRunning) => "執行中…"
    (Japanese, ShellRunning) => "実行中…"
    (English, ShellShowTerminal) => "Terminal"
    (Spanish, ShellShowTerminal) => "Terminal"
    (SimplifiedChinese, ShellShowTerminal) => "终端"
    (TraditionalChinese, ShellShowTerminal) => "終端機"
    (Japanese, ShellShowTerminal) => "ターミナル"
    (English, ShellShowTerminalHint) =>
      "Show this command in the terminal (Ctrl+C there stops it)"
    (Spanish, ShellShowTerminalHint) =>
      "Mostrar este comando en el terminal (Ctrl+C allí lo detiene)"
    (SimplifiedChinese, ShellShowTerminalHint) =>
      "在终端中显示此命令（在终端按 Ctrl+C 可停止）"
    (TraditionalChinese, ShellShowTerminalHint) =>
      "在終端機中顯示此命令（在終端機按 Ctrl+C 可停止）"
    (Japanese, ShellShowTerminalHint) =>
      "このコマンドをターミナルに表示（そこで Ctrl+C を押すと停止）"
    (English, MoonBit365PrivacyNoticeText) =>
      "Requests via MoonBit 365 are uploaded to improve the service."
    (Spanish, MoonBit365PrivacyNoticeText) =>
      "Las solicitudes vía MoonBit 365 se suben para mejorar el servicio."
    (SimplifiedChinese, MoonBit365PrivacyNoticeText) =>
      "通过 MoonBit 365 发起的请求会上传用于改进服务。"
    (TraditionalChinese, MoonBit365PrivacyNoticeText) =>
      "透過 MoonBit 365 發起的請求會上傳用於改進服務。"
    (Japanese, MoonBit365PrivacyNoticeText) =>
      "MoonBit 365 経由のリクエストはサービス改善のためアップロードされます。"
    (English, SwitchProviderLabel) => "Switch provider"
    (Spanish, SwitchProviderLabel) => "Cambiar proveedor"
    (SimplifiedChinese, SwitchProviderLabel) => "切换服务商"
    (TraditionalChinese, SwitchProviderLabel) => "切換服務商"
    (Japanese, SwitchProviderLabel) => "プロバイダーを変更"
    (English, SwitchProviderHint) => "Switch to your own API key in settings"
    (Spanish, SwitchProviderHint) =>
      "Cambiar a tu propia clave de API en ajustes"
    (SimplifiedChinese, SwitchProviderHint) =>
      "前往 API 设置切换自有密钥"
    (TraditionalChinese, SwitchProviderHint) =>
      "前往 API 設定切換自有金鑰"
    (Japanese, SwitchProviderHint) =>
      "API 設定で独自の API キーに切り替え"
    (English, GotItLabel) => "Got it"
    (Spanish, GotItLabel) => "Entendido"
    (SimplifiedChinese, GotItLabel) => "知道了"
    (TraditionalChinese, GotItLabel) => "知道了"
    (Japanese, GotItLabel) => "了解"
    (English, DismissPrivacyNoticeHint) => "Dismiss this notice"
    (Spanish, DismissPrivacyNoticeHint) => "Descartar este aviso"
    (SimplifiedChinese, DismissPrivacyNoticeHint) => "关闭此提示"
    (TraditionalChinese, DismissPrivacyNoticeHint) => "關閉此提示"
    (Japanese, DismissPrivacyNoticeHint) => "この通知を閉じる"
    (English, OpenExternalBrowser) => "Open in system browser"
    (Spanish, OpenExternalBrowser) => "Abrir en el navegador del sistema"
    (SimplifiedChinese, OpenExternalBrowser) => "在系统浏览器中打开"
    (TraditionalChinese, OpenExternalBrowser) => "在系統瀏覽器中開啟"
    (Japanese, OpenExternalBrowser) => "システムブラウザーで開く"
  }
}
