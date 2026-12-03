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
  ApproveForMe
  FullAccess
  RequestApproval
  AskDescription
  ReviewDescription
  FullAccessDescription
  PermissionHint
  PermissionLocked
  PermissionQuestion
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
  NetworkDestination
  CommandLabel
  WorkingDirectory
  RequestedRule
  AllowedPath
  AdditionalPermissions
  AllowByRule
  ApproveOnce
  ApproveSession
  DeclineLabel
  CancelLabel
  UnsupportedChoices
  ShowDetails
  NetworkApproval
  CommandApproval
  FileApproval
  PermissionRequest
  CodexNeedsInput
  ToolRequest
  GrantTurn
  GrantSession
  SubmitJson
  UnsupportedRequest
  NoChecks
  OneFile
  BranchLabel
  CreatePullRequest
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
    (English, CancelGoalEditing) =>
      "Stop editing the standing goal — the goal itself is left alone (Esc)"
    (Spanish, CancelGoalEditing) =>
      "Dejar de editar el objetivo permanente sin modificarlo (Esc)"
    (SimplifiedChinese, CancelGoalEditing) =>
      "取消编辑长期目标，保留原目标（Esc）"
    (TraditionalChinese, CancelGoalEditing) =>
      "取消編輯長期目標，保留原目標（Esc）"
    (Japanese, CancelGoalEditing) =>
      "目標の編集をキャンセルして元の目標を保持（Esc）"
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
    (English, AttachHint) =>
      "Attach images or PDF, DOCX, XLSX, PPTX documents (20 MiB per file)"
    (Spanish, AttachHint) =>
      "Adjuntar imágenes o documentos PDF, DOCX, XLSX, PPTX (20 MiB por archivo)"
    (SimplifiedChinese, AttachHint) =>
      "添加图片或 PDF、DOCX、XLSX、PPTX 文档（每个文件最多 20 MiB）"
    (TraditionalChinese, AttachHint) =>
      "新增圖片或 PDF、DOCX、XLSX、PPTX 文件（每個文件最多 20 MiB）"
    (Japanese, AttachHint) =>
      "画像または PDF、DOCX、XLSX、PPTX 文書を添付（1 ファイル最大 20 MiB）"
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
      "Upload this file to the current workspace? The original file will be kept."
    (English, UploadAttachment) => "Upload to workspace"
    (Spanish, FeedbackNeedsSignIn) => "Inicia sesión para enviar comentarios."
    (Spanish, FeedbackLoginLabel) => "Iniciar sesión"
    (Spanish, SubmittingFeedback) => "Enviando comentarios…"
    (Spanish, FeedbackSubmittedLabel) => "Comentarios enviados"
    (Spanish, ReadingImages) => "Leyendo archivos adjuntos…"
    (Spanish, PreparingAttachment) => "Preparando archivo adjunto…"
    (Spanish, CancelAttachment) => "Cancelar"
    (Spanish, UploadAttachmentQuestion) =>
      "¿Subir este archivo al espacio de trabajo actual? Se conservará el original."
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
      "将此文件上传到当前工作区？原文件会保留。"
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
      "將此文件上傳到目前工作區？原文件會保留。"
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
      "このファイルを現在のワークスペースにアップロードしますか？元のファイルは保持されます。"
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
    (English, LocalHint) =>
      "Runs in the workspace itself — click to run in a fresh git worktree"
    (Spanish, LocalHint) =>
      "Se ejecuta en el propio espacio de trabajo; haz clic para usar un nuevo worktree de Git"
    (SimplifiedChinese, LocalHint) =>
      "在当前工作区运行，点击切换到新的 Git 工作树"
    (TraditionalChinese, LocalHint) =>
      "在當前工作區執行，點選切換到新的 Git 工作樹"
    (Japanese, LocalHint) =>
      "現在のワークスペースで実行。クリックで新しい Git ワークツリーに切り替え"
    (English, WorktreeHint) =>
      "First prompt creates a git worktree and runs there — click for local"
    (Spanish, WorktreeHint) =>
      "El primer mensaje crea un worktree de Git y se ejecuta allí; haz clic para usar el modo local"
    (SimplifiedChinese, WorktreeHint) =>
      "首次发送时创建 Git 工作树并在其中运行，点击切换到本地"
    (TraditionalChinese, WorktreeHint) =>
      "首次傳送時建立 Git 工作樹並在其中執行，點選切換到本地"
    (Japanese, WorktreeHint) =>
      "最初の送信時に Git ワークツリーを作成して実行。クリックでローカルに切り替え"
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
    (English, RefuseHint) =>
      "Refuse this request; the tool reports the refusal and keeps working inside the sandbox"
    (Spanish, RefuseHint) =>
      "Rechazar esta solicitud; la herramienta notificará el rechazo y seguirá trabajando dentro del entorno aislado"
    (SimplifiedChinese, RefuseHint) =>
      "拒绝此请求，工具会报告拒绝结果并继续在沙盒中工作"
    (TraditionalChinese, RefuseHint) =>
      "拒絕此請求，工具會報告拒絕結果並繼續在沙盒中工作"
    (Japanese, RefuseHint) =>
      "要求を拒否します。ツールは拒否を報告し、サンドボックス内で作業を続行します"
    (English, DenyLabel) => "Deny"
    (Spanish, DenyLabel) => "Denegar"
    (SimplifiedChinese, DenyLabel) => "拒绝"
    (TraditionalChinese, DenyLabel) => "拒絕"
    (Japanese, DenyLabel) => "拒否"
    (English, AllowOnceHint) =>
      "Allow this one run; nothing beyond it is granted"
    (Spanish, AllowOnceHint) =>
      "Permitir solo esta ejecución, sin conceder permisos adicionales"
    (SimplifiedChinese, AllowOnceHint) =>
      "仅允许本次运行，不授予后续权限"
    (TraditionalChinese, AllowOnceHint) =>
      "僅允許本次執行，不授予後續許可權"
    (Japanese, AllowOnceHint) =>
      "今回の実行のみ許可し、以降の権限は付与しません"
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
      "Context limit reached — the next turn continues from the checkpoint summary"
    (Spanish, ContextYieldHint) =>
      "Límite de contexto alcanzado: el siguiente turno continúa desde el resumen del punto de control"
    (SimplifiedChinese, ContextYieldHint) =>
      "已达上下文上限，下一轮将从检查点摘要继续"
    (TraditionalChinese, ContextYieldHint) =>
      "已達上下文上限，下一輪將從檢查點摘要繼續"
    (Japanese, ContextYieldHint) =>
      "コンテキスト上限に達しました。次のターンはチェックポイントの要約から続行します"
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
    (English, RetryWorktreeList) =>
      "Request this workspace's worktree list again"
    (Spanish, RetryWorktreeList) =>
      "Volver a solicitar la lista de worktrees de este espacio de trabajo"
    (SimplifiedChinese, RetryWorktreeList) =>
      "重新获取此工作区的工作树列表"
    (TraditionalChinese, RetryWorktreeList) =>
      "重新獲取此工作區的工作樹列表"
    (Japanese, RetryWorktreeList) =>
      "このワークスペースのワークツリー一覧を再取得"
    (English, RetryLabel) => "Retry"
    (Spanish, RetryLabel) => "Reintentar"
    (SimplifiedChinese, RetryLabel) => "重试"
    (TraditionalChinese, RetryLabel) => "重試"
    (Japanese, RetryLabel) => "再試行"
    (English, ApproveForMe) => "Approve for me"
    (Spanish, ApproveForMe) => "Aprobar por mí"
    (SimplifiedChinese, ApproveForMe) => "代我审批"
    (TraditionalChinese, ApproveForMe) => "代我審批"
    (Japanese, ApproveForMe) => "代理で承認"
    (English, FullAccess) => "Full access"
    (Spanish, FullAccess) => "Acceso completo"
    (SimplifiedChinese, FullAccess) => "完全访问"
    (TraditionalChinese, FullAccess) => "完全訪問"
    (Japanese, FullAccess) => "フルアクセス"
    (English, RequestApproval) => "Request approval"
    (Spanish, RequestApproval) => "Solicitar aprobación"
    (SimplifiedChinese, RequestApproval) => "请求批准"
    (TraditionalChinese, RequestApproval) => "請求批准"
    (Japanese, RequestApproval) => "承認を要求"
    (English, AskDescription) =>
      "Always ask before editing outside the workspace or using the internet"
    (Spanish, AskDescription) =>
      "Preguntar siempre antes de editar fuera del espacio de trabajo o usar Internet"
    (SimplifiedChinese, AskDescription) =>
      "编辑工作区外的文件或访问互联网前始终询问"
    (TraditionalChinese, AskDescription) =>
      "編輯工作區外的檔案或訪問網際網路前始終詢問"
    (Japanese, AskDescription) =>
      "ワークスペース外のファイル編集やインターネットへのアクセス前に必ず確認"
    (English, ReviewDescription) =>
      "Ask only when the reviewer detects a risky operation"
    (Spanish, ReviewDescription) =>
      "Preguntar solo cuando el revisor detecte una operación arriesgada"
    (SimplifiedChinese, ReviewDescription) =>
      "仅在审查器检测到风险操作时询问"
    (TraditionalChinese, ReviewDescription) =>
      "僅在審查器檢測到風險操作時詢問"
    (Japanese, ReviewDescription) =>
      "レビュアーがリスクのある操作を検出した場合のみ確認"
    (English, FullAccessDescription) =>
      "Unrestricted internet access and access to any file on this computer"
    (Spanish, FullAccessDescription) =>
      "Acceso sin restricciones a Internet y a cualquier archivo de este equipo"
    (SimplifiedChinese, FullAccessDescription) =>
      "不受限制地访问互联网和此电脑上的任何文件"
    (TraditionalChinese, FullAccessDescription) =>
      "不受限制地訪問網際網路和此電腦上的任何檔案"
    (Japanese, FullAccessDescription) =>
      "インターネットとこのコンピューターの全ファイルに制限なくアクセス"
    (English, PermissionHint) => "Choose how Codex handles approval requests"
    (Spanish, PermissionHint) =>
      "Elegir cómo gestiona Codex las solicitudes de aprobación"
    (SimplifiedChinese, PermissionHint) =>
      "选择 Codex 处理审批请求的方式"
    (TraditionalChinese, PermissionHint) =>
      "選擇 Codex 處理審批請求的方式"
    (Japanese, PermissionHint) =>
      "Codex の承認要求の処理方法を選択"
    (English, PermissionLocked) =>
      "Permission mode cannot change while Codex is running"
    (Spanish, PermissionLocked) =>
      "No se pueden cambiar los permisos mientras Codex está en ejecución"
    (SimplifiedChinese, PermissionLocked) =>
      "Codex 运行期间无法更改权限模式"
    (TraditionalChinese, PermissionLocked) =>
      "Codex 執行期間無法更改許可權模式"
    (Japanese, PermissionLocked) =>
      "Codex の実行中は権限モードを変更できません"
    (English, PermissionQuestion) => "How should Codex approve operations?"
    (Spanish, PermissionQuestion) =>
      "¿Cómo debe aprobar Codex las operaciones?"
    (SimplifiedChinese, PermissionQuestion) => "Codex 应如何批准操作？"
    (TraditionalChinese, PermissionQuestion) => "Codex 應如何批准操作？"
    (Japanese, PermissionQuestion) =>
      "Codex の操作をどのように承認しますか？"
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
    (English, RequestApprovalDescription) =>
      "You confirm every permission request"
    (Spanish, RequestApprovalDescription) =>
      "Confirmas cada solicitud de permiso"
    (SimplifiedChinese, RequestApprovalDescription) =>
      "每个权限请求都由你确认"
    (TraditionalChinese, RequestApprovalDescription) =>
      "每個權限請求都由你確認"
    (Japanese, RequestApprovalDescription) =>
      "権限リクエストを毎回確認します"
    (English, AutoReviewDescription) =>
      "Review permission requests automatically. You confirm any unclear cases."
    (Spanish, AutoReviewDescription) =>
      "Las solicitudes de permiso se revisan automáticamente; tú confirmas los casos dudosos"
    (SimplifiedChinese, AutoReviewDescription) =>
      "自动审核权限请求，无法判断时由你确认"
    (TraditionalChinese, AutoReviewDescription) =>
      "自動審核權限請求，無法判斷時由你確認"
    (Japanese, AutoReviewDescription) =>
      "権限リクエストを自動で審査し、判断できない場合は手動で確認します"
    (English, AlwaysApproveLabel) => "Always approve"
    (Spanish, AlwaysApproveLabel) => "Aprobar siempre"
    (SimplifiedChinese, AlwaysApproveLabel) => "始终批准"
    (TraditionalChinese, AlwaysApproveLabel) => "一律核准"
    (Japanese, AlwaysApproveLabel) => "常に許可"
    (English, AlwaysApproveDescription) =>
      "Automatically approve tool permission requests"
    (Spanish, AlwaysApproveDescription) =>
      "Aprobar automáticamente las solicitudes de permiso de las herramientas"
    (SimplifiedChinese, AlwaysApproveDescription) =>
      "自动批准工具的权限请求"
    (TraditionalChinese, AlwaysApproveDescription) =>
      "自動核准工具的權限請求"
    (Japanese, AlwaysApproveDescription) =>
      "ツールの権限リクエストを自動で許可します"
    (English, ApprovalLocked) =>
      "The approval mode cannot change while a turn is running"
    (Spanish, ApprovalLocked) =>
      "El modo de aprobación no se puede cambiar mientras se ejecuta un turno"
    (SimplifiedChinese, ApprovalLocked) =>
      "回合运行期间无法更改审批模式"
    (TraditionalChinese, ApprovalLocked) =>
      "回合執行期間無法更改審批模式"
    (Japanese, ApprovalLocked) =>
      "ターンの実行中は承認モードを変更できません"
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
    (English, NetworkDestination) => "Network destination"
    (Spanish, NetworkDestination) => "Destino de red"
    (SimplifiedChinese, NetworkDestination) => "网络目标"
    (TraditionalChinese, NetworkDestination) => "網路目標"
    (Japanese, NetworkDestination) => "ネットワークの接続先"
    (English, CommandLabel) => "Command"
    (Spanish, CommandLabel) => "Comando"
    (SimplifiedChinese, CommandLabel) => "命令"
    (TraditionalChinese, CommandLabel) => "命令"
    (Japanese, CommandLabel) => "コマンド"
    (English, WorkingDirectory) => "Working directory"
    (Spanish, WorkingDirectory) => "Directorio de trabajo"
    (SimplifiedChinese, WorkingDirectory) => "工作目录"
    (TraditionalChinese, WorkingDirectory) => "工作目錄"
    (Japanese, WorkingDirectory) => "作業ディレクトリ"
    (English, RequestedRule) => "Requested rule"
    (Spanish, RequestedRule) => "Regla solicitada"
    (SimplifiedChinese, RequestedRule) => "请求的规则"
    (TraditionalChinese, RequestedRule) => "請求的規則"
    (Japanese, RequestedRule) => "要求されたルール"
    (English, AllowedPath) => "Allowed path"
    (Spanish, AllowedPath) => "Ruta permitida"
    (SimplifiedChinese, AllowedPath) => "允许的路径"
    (TraditionalChinese, AllowedPath) => "允許的路徑"
    (Japanese, AllowedPath) => "許可するパス"
    (English, AdditionalPermissions) => "Additional permissions"
    (Spanish, AdditionalPermissions) => "Permisos adicionales"
    (SimplifiedChinese, AdditionalPermissions) => "额外权限"
    (TraditionalChinese, AdditionalPermissions) => "額外許可權"
    (Japanese, AdditionalPermissions) => "追加の権限"
    (English, AllowByRule) => "Allow by rule"
    (Spanish, AllowByRule) => "Permitir mediante regla"
    (SimplifiedChinese, AllowByRule) => "按规则允许"
    (TraditionalChinese, AllowByRule) => "按規則允許"
    (Japanese, AllowByRule) => "ルールに従って許可"
    (English, ApproveOnce) => "Approve once"
    (Spanish, ApproveOnce) => "Aprobar una vez"
    (SimplifiedChinese, ApproveOnce) => "批准一次"
    (TraditionalChinese, ApproveOnce) => "批准一次"
    (Japanese, ApproveOnce) => "今回のみ承認"
    (English, ApproveSession) => "Approve for session"
    (Spanish, ApproveSession) => "Aprobar para la sesión"
    (SimplifiedChinese, ApproveSession) => "在此会话中批准"
    (TraditionalChinese, ApproveSession) => "在此會話中批准"
    (Japanese, ApproveSession) => "このセッションで承認"
    (English, DeclineLabel) => "Decline"
    (Spanish, DeclineLabel) => "Rechazar"
    (SimplifiedChinese, DeclineLabel) => "拒绝"
    (TraditionalChinese, DeclineLabel) => "拒絕"
    (Japanese, DeclineLabel) => "拒否"
    (English, CancelLabel) => "Cancel"
    (Spanish, CancelLabel) => "Cancelar"
    (SimplifiedChinese, CancelLabel) => "取消"
    (TraditionalChinese, CancelLabel) => "取消"
    (Japanese, CancelLabel) => "キャンセル"
    (English, UnsupportedChoices) =>
      "This app version cannot answer the advertised approval choices."
    (Spanish, UnsupportedChoices) =>
      "Esta versión de la aplicación no puede responder a las opciones de aprobación indicadas."
    (SimplifiedChinese, UnsupportedChoices) =>
      "此应用版本无法处理提供的审批选项。"
    (TraditionalChinese, UnsupportedChoices) =>
      "此應用版本無法處理提供的審批選項。"
    (Japanese, UnsupportedChoices) =>
      "このアプリのバージョンでは、指定された承認オプションを処理できません。"
    (English, ShowDetails) => "Show details"
    (Spanish, ShowDetails) => "Mostrar detalles"
    (SimplifiedChinese, ShowDetails) => "显示详情"
    (TraditionalChinese, ShowDetails) => "顯示詳情"
    (Japanese, ShowDetails) => "詳細を表示"
    (English, NetworkApproval) => "Network access approval"
    (Spanish, NetworkApproval) => "Aprobación de acceso a la red"
    (SimplifiedChinese, NetworkApproval) => "网络访问审批"
    (TraditionalChinese, NetworkApproval) => "網路訪問審批"
    (Japanese, NetworkApproval) => "ネットワークアクセスの承認"
    (English, CommandApproval) => "Command approval"
    (Spanish, CommandApproval) => "Aprobación de comando"
    (SimplifiedChinese, CommandApproval) => "命令审批"
    (TraditionalChinese, CommandApproval) => "命令審批"
    (Japanese, CommandApproval) => "コマンドの承認"
    (English, FileApproval) => "File change approval"
    (Spanish, FileApproval) => "Aprobación de cambios en archivos"
    (SimplifiedChinese, FileApproval) => "文件更改审批"
    (TraditionalChinese, FileApproval) => "檔案更改審批"
    (Japanese, FileApproval) => "ファイル変更の承認"
    (English, PermissionRequest) => "Permission request"
    (Spanish, PermissionRequest) => "Solicitud de permisos"
    (SimplifiedChinese, PermissionRequest) => "权限请求"
    (TraditionalChinese, PermissionRequest) => "許可權請求"
    (Japanese, PermissionRequest) => "権限の要求"
    (English, CodexNeedsInput) => "Codex needs your input"
    (Spanish, CodexNeedsInput) => "Codex necesita tu respuesta"
    (SimplifiedChinese, CodexNeedsInput) => "Codex 需要你的输入"
    (TraditionalChinese, CodexNeedsInput) => "Codex 需要你的輸入"
    (Japanese, CodexNeedsInput) => "Codex が入力を求めています"
    (English, ToolRequest) => "Tool request"
    (Spanish, ToolRequest) => "Solicitud de herramienta"
    (SimplifiedChinese, ToolRequest) => "工具请求"
    (TraditionalChinese, ToolRequest) => "工具請求"
    (Japanese, ToolRequest) => "ツールの要求"
    (English, GrantTurn) => "Grant for turn"
    (Spanish, GrantTurn) => "Conceder para el turno"
    (SimplifiedChinese, GrantTurn) => "本轮允许"
    (TraditionalChinese, GrantTurn) => "本輪允許"
    (Japanese, GrantTurn) => "このターンで許可"
    (English, GrantSession) => "Grant for session"
    (Spanish, GrantSession) => "Conceder para la sesión"
    (SimplifiedChinese, GrantSession) => "本会话允许"
    (TraditionalChinese, GrantSession) => "本會話允許"
    (Japanese, GrantSession) => "このセッションで許可"
    (English, SubmitJson) => "Submit JSON"
    (Spanish, SubmitJson) => "Enviar JSON"
    (SimplifiedChinese, SubmitJson) => "提交 JSON"
    (TraditionalChinese, SubmitJson) => "提交 JSON"
    (Japanese, SubmitJson) => "JSON を送信"
    (English, UnsupportedRequest) => "Unsupported app-server request:\n"
    (Spanish, UnsupportedRequest) => "Solicitud de app-server no compatible:\n"
    (SimplifiedChinese, UnsupportedRequest) =>
      "不支持的应用服务请求：\n"
    (TraditionalChinese, UnsupportedRequest) =>
      "不支援的應用服務請求：\n"
    (Japanese, UnsupportedRequest) =>
      "未対応のアプリサーバー要求：\n"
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
      "Shell mode: Enter runs this command in the terminal and sends its output. Delete the ! to leave."
    (Spanish, ShellModeHint) =>
      "Modo shell: Intro ejecuta este comando en el terminal y envía su salida. Borra el ! para salir."
    (SimplifiedChinese, ShellModeHint) =>
      "Shell 模式：按 Enter 在终端中运行此命令并发送输出。删除 ! 即可退出。"
    (TraditionalChinese, ShellModeHint) =>
      "Shell 模式：按 Enter 在終端機中執行此命令並傳送輸出。刪除 ! 即可離開。"
    (Japanese, ShellModeHint) =>
      "シェルモード：Enter でこのコマンドをターミナルで実行し、出力を送信します。! を消すと終了します。"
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
      "Using the MoonBit 365 provider uploads request data to improve MoonBit 365."
    (Spanish, MoonBit365PrivacyNoticeText) =>
      "Al usar el proveedor de MoonBit 365, los datos de las solicitudes se suben para mejorar MoonBit 365."
    (SimplifiedChinese, MoonBit365PrivacyNoticeText) =>
      "使用 MoonBit 365 服务商时，请求数据会上传并用于改进 MoonBit 365。"
    (TraditionalChinese, MoonBit365PrivacyNoticeText) =>
      "使用 MoonBit 365 服務商時，請求資料會上傳並用於改進 MoonBit 365。"
    (Japanese, MoonBit365PrivacyNoticeText) =>
      "MoonBit 365 プロバイダーを使用すると、リクエストデータがアップロードされ MoonBit 365 の改善に使用されます。"
    (English, SwitchProviderLabel) => "Switch provider"
    (Spanish, SwitchProviderLabel) => "Cambiar proveedor"
    (SimplifiedChinese, SwitchProviderLabel) => "切换服务商"
    (TraditionalChinese, SwitchProviderLabel) => "切換服務商"
    (Japanese, SwitchProviderLabel) => "プロバイダーを変更"
    (English, SwitchProviderHint) =>
      "Open API settings to switch to your own API key provider"
    (Spanish, SwitchProviderHint) =>
      "Abrir configuración de API para cambiar a tu propio proveedor con clave de API"
    (SimplifiedChinese, SwitchProviderHint) =>
      "打开 API 设置以切换为自带 API 密钥的服务商"
    (TraditionalChinese, SwitchProviderHint) =>
      "開啟 API 設定以切換為自帶 API 金鑰的服務商"
    (Japanese, SwitchProviderHint) =>
      "API 設定を開いてご自身の API キーを使うプロバイダーに切り替えます"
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
  }
}
