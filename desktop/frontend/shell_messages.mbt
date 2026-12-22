// Feature-owned UI messages; both locales are exhaustive.

///|
priv enum ShellMessage {
  NavigationLoading
  NavigationMissing
  NavigationInvalid
  HostIncompatibleNotice
  NavigationRetry
  BackToCloudChats
  NewChatLabel
  ArchiveHint
  RestoreHint
  DeleteArchivedHint
  LoadingDevice
  NoDevices
  NoOnlineDevice
  ArchivedReadOnly
  RestoreBeforeContinue
  RestoreLabel
  ExportConversation
  SubagentTranscripts
  EmptySubagentTranscript
  HideTerminal
  ShowTerminal
  ShowPanel
  HidePanel
  OpenProject
  ProjectOnboarding
  AddProject
  OpeningChat
  ConnectingDevice
  CheckingSignIn
  TryAgain
  SignInLabel
  GuestUnavailableTitle
  GuestUnavailableDetail
  BrowserAccess
  CheckingDevice
  CannotLoadDevice
  WaitingConnection
  BringOnline
  DeviceUnavailable
  DeviceNotInAccount
  RefreshLabel
  DeviceLinkRequired
  DeviceLinkDescription
  SigningOut
  SignOutLabel
  LoadingConversation
  LoadingConversations
  StatusWaitingBridge
  StatusReconnecting
  StatusReady
  StatusSetupRequired
  StatusApiKeyRequired
  StatusRunning
  StatusCancelling
  StatusStep(Int32?)
  StatusFailed
  StatusErrored
  CannotLoadConversation
  CannotLoadConversations
  RetryLabel
  ScheduleReadOnly
  ViewTask
  DisconnectedLabel
  SetupDeepSeek
  SetupGlm
  SetupOpenRouter
  SetupMoonBit365
  SetupOpenAIOAuth
  SetupEndpoint
  NotNow
  DoneLabel
  DismissLabel
  CancelLabel
  SendLabel
  ArtifactFollowupDefaultTitle
  DeleteChatQuestion
  DeletePermanently
  NoEndpoint
  NoGlmKey
  NoOpenRouterKey
  NoMoonBit365Account
  NoOpenAIOAuthAccount
  NoDeepSeekKey
  SubmitFeedback
  CompactContext
  ShellTerminalUnavailable
  ShellNotSupported
  ShellWorktreeFailed
  SetGoal
  UltraReview
  SimplifyProject
  ShrinkApi
  DreamConsolidate
  ContinuePrompt
  GoalPlaceholder
  EditQueuePlaceholder
  QueuePlaceholder
  SteerPlaceholder
  AskPlaceholder
}

///|
fn shell_text(locale : @i18n.Locale, message : ShellMessage) -> String {
  match (locale, message) {
    (English, SubagentTranscripts) => "Subagent transcripts"
    (SimplifiedChinese, SubagentTranscripts) => "子智能体对话记录"
    (TraditionalChinese, SubagentTranscripts) => "子代理程式對話記錄"
    (Japanese, SubagentTranscripts) => "サブエージェントの会話履歴"
    (Spanish, SubagentTranscripts) => "Conversaciones de subagentes"
    (English, EmptySubagentTranscript) => "No messages yet."
    (SimplifiedChinese, EmptySubagentTranscript) => "暂无消息。"
    (TraditionalChinese, EmptySubagentTranscript) => "尚無訊息。"
    (Japanese, EmptySubagentTranscript) =>
      "メッセージはまだありません。"
    (Spanish, EmptySubagentTranscript) => "Todavía no hay mensajes."
    (English, NavigationLoading) => "Loading destination…"
    (Spanish, NavigationLoading) => "Cargando destino…"
    (SimplifiedChinese, NavigationLoading) => "正在加载目标…"
    (TraditionalChinese, NavigationLoading) => "正在載入目標…"
    (Japanese, NavigationLoading) => "移動先を読み込み中…"
    (English, NavigationMissing) =>
      "This destination no longer exists or is no longer attached."
    (Spanish, NavigationMissing) =>
      "Este destino ya no existe o no está conectado."
    (SimplifiedChinese, NavigationMissing) =>
      "此目标已不存在，或其工作区已移除。"
    (TraditionalChinese, NavigationMissing) =>
      "此目標已不存在，或其工作區已移除。"
    (Japanese, NavigationMissing) =>
      "移動先が存在しないか、ワークスペースが解除されています。"
    (English, HostIncompatibleNotice) =>
      "Incompatible MoonBit 365 version on this host. Update it there and reload."
    (Spanish, HostIncompatibleNotice) =>
      "Versión incompatible de MoonBit 365 en ese equipo. Actualízalo allí y recarga."
    (SimplifiedChinese, HostIncompatibleNotice) =>
      "主机上的 MoonBit 365 版本不兼容，请在该电脑更新后刷新页面。"
    (TraditionalChinese, HostIncompatibleNotice) =>
      "主機上的 MoonBit 365 版本不相容，請在該電腦更新後重新整理。"
    (Japanese, HostIncompatibleNotice) =>
      "この PC の MoonBit 365 は非対応バージョンです。更新してから再読み込みしてください。"
    (English, NavigationInvalid) => "This page address is invalid."
    (Spanish, NavigationInvalid) =>
      "La dirección de esta página no es válida."
    (SimplifiedChinese, NavigationInvalid) => "页面地址无效。"
    (TraditionalChinese, NavigationInvalid) => "頁面位址無效。"
    (Japanese, NavigationInvalid) =>
      "ページのアドレスが無効です。"
    (English, BackToCloudChats) => "Back to cloud chats"
    (SimplifiedChinese, BackToCloudChats) => "返回云端对话"
    (TraditionalChinese, BackToCloudChats) => "返回雲端對話"
    (Spanish, BackToCloudChats) => "Volver a los chats en la nube"
    (Japanese, BackToCloudChats) => "クラウドチャットに戻る"
    (English, NavigationRetry) => "Retry"
    (Spanish, NavigationRetry) => "Reintentar"
    (SimplifiedChinese, NavigationRetry) => "重试"
    (TraditionalChinese, NavigationRetry) => "重試"
    (Japanese, NavigationRetry) => "再試行"
    (English, NewChatLabel) => "New chat"
    (Spanish, NewChatLabel) => "Nueva conversación"
    (SimplifiedChinese, NewChatLabel) => "新建对话"
    (TraditionalChinese, NewChatLabel) => "新建對話"
    (Japanese, NewChatLabel) => "新しいチャット"
    (English, ArchiveHint) =>
      "Archive — tuck this chat away; its files stay where they are"
    (Spanish, ArchiveHint) =>
      "Archivar: guardar esta conversación; sus archivos permanecen donde están"
    (SimplifiedChinese, ArchiveHint) =>
      "归档此对话，文件保留在原处"
    (TraditionalChinese, ArchiveHint) =>
      "歸檔此對話，檔案保留在原處"
    (Japanese, ArchiveHint) =>
      "このチャットをアーカイブし、ファイルはそのまま保持"
    (English, RestoreHint) => "Restore this conversation to the sidebar"
    (Spanish, RestoreHint) => "Restaurar esta conversación en la barra lateral"
    (SimplifiedChinese, RestoreHint) => "将此对话恢复到侧边栏"
    (TraditionalChinese, RestoreHint) => "將此對話恢復到側邊欄"
    (Japanese, RestoreHint) => "このチャットをサイドバーに復元"
    (English, DeleteArchivedHint) =>
      "Permanently delete this archived conversation"
    (Spanish, DeleteArchivedHint) =>
      "Eliminar esta conversación archivada de forma permanente"
    (SimplifiedChinese, DeleteArchivedHint) => "永久删除此归档对话"
    (TraditionalChinese, DeleteArchivedHint) => "永久刪除此歸檔對話"
    (Japanese, DeleteArchivedHint) =>
      "このアーカイブ済みチャットを完全に削除"
    (English, LoadingDevice) => "Loading device…"
    (Spanish, LoadingDevice) => "Cargando dispositivo…"
    (SimplifiedChinese, LoadingDevice) => "正在加载设备…"
    (TraditionalChinese, LoadingDevice) => "正在載入裝置…"
    (Japanese, LoadingDevice) => "デバイスを読み込み中…"
    (English, NoDevices) =>
      "No devices yet · In MoonBit 365, sign in (Settings → General) and enable Remote control (Settings → Remote)."
    (Spanish, NoDevices) =>
      "Sin dispositivos · En MoonBit 365, inicia sesión (Ajustes → General) y activa Control remoto (Ajustes → Remoto)."
    (SimplifiedChinese, NoDevices) =>
      "尚无设备 · 在 MoonBit 365 中登录（设置 → 通用）并开启远程控制（设置 → 远程）。"
    (TraditionalChinese, NoDevices) =>
      "尚無裝置 · 在 MoonBit 365 中登入（設定 → 一般）並開啟遠端控制（設定 → 遠端）。"
    (Japanese, NoDevices) =>
      "デバイスなし · MoonBit 365 でログイン（設定 → 一般）し、リモート操作（設定 → リモート）を有効にしてください。"
    (English, NoOnlineDevice) => "No online device — reconnecting…"
    (Spanish, NoOnlineDevice) =>
      "No hay dispositivos en línea; reconectando…"
    (SimplifiedChinese, NoOnlineDevice) =>
      "没有在线设备，正在重新连接…"
    (TraditionalChinese, NoOnlineDevice) =>
      "沒有線上裝置，正在重新連線…"
    (Japanese, NoOnlineDevice) =>
      "オンラインのデバイスがありません。再接続中…"
    (English, ArchivedReadOnly) => "Archived conversation · Read only"
    (Spanish, ArchivedReadOnly) => "Conversación archivada · Solo lectura"
    (SimplifiedChinese, ArchivedReadOnly) => "已归档对话 · 只读"
    (TraditionalChinese, ArchivedReadOnly) => "已歸檔對話 · 唯讀"
    (Japanese, ArchivedReadOnly) =>
      "アーカイブ済みチャット · 読み取り専用"
    (English, RestoreBeforeContinue) =>
      "Restore this conversation before continuing it"
    (Spanish, RestoreBeforeContinue) =>
      "Restaura esta conversación antes de continuar"
    (SimplifiedChinese, RestoreBeforeContinue) =>
      "恢复此对话后即可继续"
    (TraditionalChinese, RestoreBeforeContinue) =>
      "恢復此對話後即可繼續"
    (Japanese, RestoreBeforeContinue) =>
      "続行するにはこのチャットを復元してください"
    (English, RestoreLabel) => "Restore"
    (Spanish, RestoreLabel) => "Restaurar"
    (SimplifiedChinese, RestoreLabel) => "恢复"
    (TraditionalChinese, RestoreLabel) => "恢復"
    (Japanese, RestoreLabel) => "復元"
    (English, ExportConversation) => "Export"
    (Spanish, ExportConversation) => "Exportar"
    (SimplifiedChinese, ExportConversation) => "导出"
    (TraditionalChinese, ExportConversation) => "匯出"
    (Japanese, ExportConversation) => "エクスポート"
    (English, HideTerminal) => "Hide terminal (Ctrl+`)"
    (Spanish, HideTerminal) => "Ocultar terminal (Ctrl+`)"
    (SimplifiedChinese, HideTerminal) => "隐藏终端（Ctrl+`）"
    (TraditionalChinese, HideTerminal) => "隱藏終端（Ctrl+`）"
    (Japanese, HideTerminal) => "ターミナルを非表示（Ctrl+`）"
    (English, ShowTerminal) => "Show terminal (Ctrl+`)"
    (Spanish, ShowTerminal) => "Mostrar terminal (Ctrl+`)"
    (SimplifiedChinese, ShowTerminal) => "显示终端（Ctrl+`）"
    (TraditionalChinese, ShowTerminal) => "顯示終端（Ctrl+`）"
    (Japanese, ShowTerminal) => "ターミナルを表示（Ctrl+`）"
    (English, ShowPanel) => "Show panel"
    (Spanish, ShowPanel) => "Mostrar panel"
    (SimplifiedChinese, ShowPanel) => "显示面板"
    (TraditionalChinese, ShowPanel) => "顯示面板"
    (Japanese, ShowPanel) => "パネルを表示"
    (English, HidePanel) => "Hide panel"
    (Spanish, HidePanel) => "Ocultar panel"
    (SimplifiedChinese, HidePanel) => "隐藏面板"
    (TraditionalChinese, HidePanel) => "隱藏面板"
    (Japanese, HidePanel) => "パネルを非表示"
    (English, OpenProject) => "Open a project"
    (Spanish, OpenProject) => "Abrir un proyecto"
    (SimplifiedChinese, OpenProject) => "打开项目"
    (TraditionalChinese, OpenProject) => "開啟專案"
    (Japanese, OpenProject) => "プロジェクトを開く"
    (English, ProjectOnboarding) =>
      "Open a project folder to start your first chat."
    (Spanish, ProjectOnboarding) =>
      "Añade una carpeta de proyecto para abrir tu primer chat."
    (SimplifiedChinese, ProjectOnboarding) =>
      "添加项目目录，即可开始首个对话。"
    (TraditionalChinese, ProjectOnboarding) =>
      "新增專案目錄，即可開始首個對話。"
    (Japanese, ProjectOnboarding) =>
      "プロジェクトフォルダーを追加して最初のチャットを始めましょう。"
    (English, AddProject) => "Add a project"
    (Spanish, AddProject) => "Añadir un proyecto"
    (SimplifiedChinese, AddProject) => "添加项目"
    (TraditionalChinese, AddProject) => "新增專案"
    (Japanese, AddProject) => "プロジェクトを追加"
    (English, OpeningChat) => "Opening a chat…"
    (Spanish, OpeningChat) => "Abriendo conversación…"
    (SimplifiedChinese, OpeningChat) => "正在打开对话…"
    (TraditionalChinese, OpeningChat) => "正在開啟對話…"
    (Japanese, OpeningChat) => "チャットを開いています…"
    (English, ConnectingDevice) => "Connecting to this device…"
    (Spanish, ConnectingDevice) => "Conectando con este dispositivo…"
    (SimplifiedChinese, ConnectingDevice) => "正在连接此设备…"
    (TraditionalChinese, ConnectingDevice) => "正在連線此裝置…"
    (Japanese, ConnectingDevice) => "このデバイスに接続中…"
    (English, CheckingSignIn) => "Checking sign-in…"
    (Spanish, CheckingSignIn) => "Comprobando inicio de sesión…"
    (SimplifiedChinese, CheckingSignIn) => "正在检查登录状态…"
    (TraditionalChinese, CheckingSignIn) => "正在檢查登入狀態…"
    (Japanese, CheckingSignIn) => "ログイン状態を確認中…"
    (English, TryAgain) => "Try again"
    (Spanish, TryAgain) => "Intentar de nuevo"
    (SimplifiedChinese, TryAgain) => "重试"
    (TraditionalChinese, TryAgain) => "重試"
    (Japanese, TryAgain) => "再試行"
    (English, SignInLabel) => "Sign in"
    (Spanish, SignInLabel) => "Iniciar sesión"
    (SimplifiedChinese, SignInLabel) => "登录"
    (TraditionalChinese, SignInLabel) => "登入"
    (Japanese, SignInLabel) => "ログイン"
    (English, GuestUnavailableTitle) => "Guest access is currently unavailable"
    (Spanish, GuestUnavailableTitle) =>
      "El acceso de invitado no está disponible en este momento"
    (SimplifiedChinese, GuestUnavailableTitle) =>
      "当前暂时无法使用游客体验"
    (TraditionalChinese, GuestUnavailableTitle) =>
      "目前暫時無法使用訪客體驗"
    (Japanese, GuestUnavailableTitle) =>
      "現在ゲスト体験をご利用いただけません"
    (English, GuestUnavailableDetail) =>
      "Sign in to continue using MoonBit 365."
    (Spanish, GuestUnavailableDetail) =>
      "Inicia sesión para seguir usando MoonBit 365."
    (SimplifiedChinese, GuestUnavailableDetail) =>
      "登录后即可继续使用 MoonBit 365。"
    (TraditionalChinese, GuestUnavailableDetail) =>
      "登入後即可繼續使用 MoonBit 365。"
    (Japanese, GuestUnavailableDetail) =>
      "ログインすると MoonBit 365 を引き続きご利用いただけます。"
    (English, BrowserAccess) =>
      "Access this MoonBit 365 device from your browser."
    (Spanish, BrowserAccess) =>
      "Accede a este dispositivo MoonBit 365 desde el navegador."
    (SimplifiedChinese, BrowserAccess) =>
      "通过浏览器访问此 MoonBit 365 设备。"
    (TraditionalChinese, BrowserAccess) =>
      "透過瀏覽器訪問此 MoonBit 365 裝置。"
    (Japanese, BrowserAccess) =>
      "ブラウザーからこの MoonBit 365 デバイスにアクセスします。"
    (English, CheckingDevice) => "Checking device…"
    (Spanish, CheckingDevice) => "Comprobando dispositivo…"
    (SimplifiedChinese, CheckingDevice) => "正在检查设备…"
    (TraditionalChinese, CheckingDevice) => "正在檢查裝置…"
    (Japanese, CheckingDevice) => "デバイスを確認中…"
    (English, CannotLoadDevice) => "Can't load device"
    (Spanish, CannotLoadDevice) => "No se puede cargar el dispositivo"
    (SimplifiedChinese, CannotLoadDevice) => "无法加载设备"
    (TraditionalChinese, CannotLoadDevice) => "無法載入裝置"
    (Japanese, CannotLoadDevice) => "デバイスを読み込めません"
    (English, WaitingConnection) => "Waiting for this device's connection."
    (Spanish, WaitingConnection) =>
      "Esperando la conexión de este dispositivo."
    (SimplifiedChinese, WaitingConnection) => "正在等待此设备连接。"
    (TraditionalChinese, WaitingConnection) => "正在等待此裝置連線。"
    (Japanese, WaitingConnection) =>
      "このデバイスの接続を待機中です。"
    (English, BringOnline) => "Bring this device online, then refresh."
    (Spanish, BringOnline) => "Conecta este dispositivo y luego actualiza."
    (SimplifiedChinese, BringOnline) =>
      "请将此设备联网，然后刷新。"
    (TraditionalChinese, BringOnline) =>
      "請將此裝置聯網，然後重新整理。"
    (Japanese, BringOnline) =>
      "このデバイスをオンラインにしてから更新してください。"
    (English, DeviceUnavailable) => "Device unavailable"
    (Spanish, DeviceUnavailable) => "Dispositivo no disponible"
    (SimplifiedChinese, DeviceUnavailable) => "设备不可用"
    (TraditionalChinese, DeviceUnavailable) => "裝置不可用"
    (Japanese, DeviceUnavailable) => "デバイスを利用できません"
    (English, DeviceNotInAccount) =>
      "This device is not available to the signed-in account."
    (Spanish, DeviceNotInAccount) =>
      "Este dispositivo no está disponible para la cuenta actual."
    (SimplifiedChinese, DeviceNotInAccount) =>
      "当前登录的账号无法访问此设备。"
    (TraditionalChinese, DeviceNotInAccount) =>
      "當前登入的帳號無法訪問此裝置。"
    (Japanese, DeviceNotInAccount) =>
      "現在のアカウントではこのデバイスにアクセスできません。"
    (English, RefreshLabel) => "Refresh"
    (Spanish, RefreshLabel) => "Actualizar"
    (SimplifiedChinese, RefreshLabel) => "刷新"
    (TraditionalChinese, RefreshLabel) => "重新整理"
    (Japanese, RefreshLabel) => "更新"
    (English, DeviceLinkRequired) => "Device link required"
    (Spanish, DeviceLinkRequired) => "Se requiere un enlace de dispositivo"
    (SimplifiedChinese, DeviceLinkRequired) => "需要设备链接"
    (TraditionalChinese, DeviceLinkRequired) => "需要裝置連結"
    (Japanese, DeviceLinkRequired) => "デバイスのリンクが必要です"
    (English, DeviceLinkDescription) =>
      "Open this page from MoonBit 365 (Settings → Remote) to select a device."
    (Spanish, DeviceLinkDescription) =>
      "Abre esta página desde MoonBit 365 (Ajustes → Remoto) para elegir un dispositivo."
    (SimplifiedChinese, DeviceLinkDescription) =>
      "请从 MoonBit 365 的「设置 → 远程」打开此页面以指定设备。"
    (TraditionalChinese, DeviceLinkDescription) =>
      "請從 MoonBit 365 的「設定 → 遠端」開啟此頁面以指定裝置。"
    (Japanese, DeviceLinkDescription) =>
      "デバイスを識別するため、MoonBit 365 の「設定 → リモート」から開いてください。"
    (English, SigningOut) => "Signing out…"
    (Spanish, SigningOut) => "Cerrando sesión…"
    (SimplifiedChinese, SigningOut) => "正在退出登录…"
    (TraditionalChinese, SigningOut) => "正在退出登入…"
    (Japanese, SigningOut) => "ログアウト中…"
    (English, SignOutLabel) => "Sign out"
    (Spanish, SignOutLabel) => "Cerrar sesión"
    (SimplifiedChinese, SignOutLabel) => "退出登录"
    (TraditionalChinese, SignOutLabel) => "退出登入"
    (Japanese, SignOutLabel) => "ログアウト"
    (English, StatusWaitingBridge) => "Waiting for bridge"
    (Spanish, StatusWaitingBridge) => "Esperando conexión con el puente"
    (SimplifiedChinese, StatusWaitingBridge) => "正在等待连接桥"
    (TraditionalChinese, StatusWaitingBridge) => "正在等待連線橋"
    (Japanese, StatusWaitingBridge) => "ブリッジ接続を待機中"
    (English, StatusReconnecting) => "Reconnecting…"
    (Spanish, StatusReconnecting) => "Reconectando…"
    (SimplifiedChinese, StatusReconnecting) => "正在重连…"
    (TraditionalChinese, StatusReconnecting) => "正在重新連線…"
    (Japanese, StatusReconnecting) => "再接続中…"
    (English, StatusReady) => "Ready"
    (Spanish, StatusReady) => "Listo"
    (SimplifiedChinese, StatusReady) => "就绪"
    (TraditionalChinese, StatusReady) => "就緒"
    (Japanese, StatusReady) => "準備完了"
    (English, StatusSetupRequired) => "Setup required"
    (Spanish, StatusSetupRequired) => "Se requiere configuración"
    (SimplifiedChinese, StatusSetupRequired) => "需要设置"
    (TraditionalChinese, StatusSetupRequired) => "需要設定"
    (Japanese, StatusSetupRequired) => "設定が必要です"
    (English, StatusApiKeyRequired) => "API key required"
    (Spanish, StatusApiKeyRequired) => "Se requiere una clave de API"
    (SimplifiedChinese, StatusApiKeyRequired) => "需要 API 密钥"
    (TraditionalChinese, StatusApiKeyRequired) => "需要 API 金鑰"
    (Japanese, StatusApiKeyRequired) => "API キーが必要です"
    (English, StatusRunning) => "Running"
    (Spanish, StatusRunning) => "En ejecución"
    (SimplifiedChinese, StatusRunning) => "运行中"
    (TraditionalChinese, StatusRunning) => "執行中"
    (Japanese, StatusRunning) => "実行中"
    (English, StatusCancelling) => "Cancelling"
    (Spanish, StatusCancelling) => "Cancelando"
    (SimplifiedChinese, StatusCancelling) => "正在取消"
    (TraditionalChinese, StatusCancelling) => "正在取消"
    (Japanese, StatusCancelling) => "キャンセル中"
    (English, StatusStep(step)) =>
      if step is Some(step) {
        "Step \{step}"
      } else {
        "Step"
      }
    (Spanish, StatusStep(step)) =>
      if step is Some(step) {
        "Paso \{step}"
      } else {
        "Paso"
      }
    (SimplifiedChinese, StatusStep(step)) =>
      if step is Some(step) {
        "第 \{step} 步"
      } else {
        "执行步骤"
      }
    (TraditionalChinese, StatusStep(step)) =>
      if step is Some(step) {
        "第 \{step} 步"
      } else {
        "執行步驟"
      }
    (Japanese, StatusStep(step)) =>
      if step is Some(step) {
        "ステップ \{step}"
      } else {
        "実行ステップ"
      }
    (English, StatusFailed) => "Failed"
    (Spanish, StatusFailed) => "Falló"
    (SimplifiedChinese, StatusFailed) => "失败"
    (TraditionalChinese, StatusFailed) => "失敗"
    (Japanese, StatusFailed) => "失敗"
    (English, StatusErrored) => "Error"
    (Spanish, StatusErrored) => "Error"
    (SimplifiedChinese, StatusErrored) => "错误"
    (TraditionalChinese, StatusErrored) => "錯誤"
    (Japanese, StatusErrored) => "エラー"
    (English, LoadingConversation) => "Loading conversation…"
    (Spanish, LoadingConversation) => "Cargando conversación…"
    (SimplifiedChinese, LoadingConversation) => "正在加载对话…"
    (TraditionalChinese, LoadingConversation) => "正在載入對話…"
    (Japanese, LoadingConversation) => "チャットを読み込み中…"
    (English, LoadingConversations) => "Loading chats…"
    (Spanish, LoadingConversations) => "Cargando conversaciones…"
    (SimplifiedChinese, LoadingConversations) => "正在加载对话…"
    (TraditionalChinese, LoadingConversations) => "正在載入對話…"
    (Japanese, LoadingConversations) =>
      "チャット一覧を読み込み中…"
    (English, CannotLoadConversation) => "Could not load conversation"
    (Spanish, CannotLoadConversation) => "No se pudo cargar la conversación"
    (SimplifiedChinese, CannotLoadConversation) => "无法加载对话"
    (TraditionalChinese, CannotLoadConversation) => "無法載入對話"
    (Japanese, CannotLoadConversation) => "チャットを読み込めません"
    (English, CannotLoadConversations) => "Couldn’t load chats"
    (Spanish, CannotLoadConversations) =>
      "No se pudieron cargar las conversaciones"
    (SimplifiedChinese, CannotLoadConversations) => "无法加载对话"
    (TraditionalChinese, CannotLoadConversations) => "無法載入對話"
    (Japanese, CannotLoadConversations) =>
      "チャット一覧を読み込めません"
    (English, RetryLabel) => "Retry"
    (Spanish, RetryLabel) => "Reintentar"
    (SimplifiedChinese, RetryLabel) => "重试"
    (TraditionalChinese, RetryLabel) => "重試"
    (Japanese, RetryLabel) => "再試行"
    (English, ScheduleReadOnly) => "Scheduled task · Read only while running"
    (Spanish, ScheduleReadOnly) =>
      "Tarea programada · Solo lectura durante la ejecución"
    (SimplifiedChinese, ScheduleReadOnly) =>
      "定时任务 · 运行期间只读"
    (TraditionalChinese, ScheduleReadOnly) =>
      "定時任務 · 執行期間唯讀"
    (Japanese, ScheduleReadOnly) =>
      "スケジュールタスク · 実行中は読み取り専用"
    (English, ViewTask) => "View task"
    (Spanish, ViewTask) => "Ver tarea"
    (SimplifiedChinese, ViewTask) => "查看任务"
    (TraditionalChinese, ViewTask) => "檢視任務"
    (Japanese, ViewTask) => "タスクを表示"
    (English, DisconnectedLabel) => "Disconnected"
    (Spanish, DisconnectedLabel) => "Desconectado"
    (SimplifiedChinese, DisconnectedLabel) => "已断开连接"
    (TraditionalChinese, DisconnectedLabel) => "已斷開連線"
    (Japanese, DisconnectedLabel) => "切断済み"
    (English, SetupDeepSeek) => "Set up your DeepSeek API key"
    (Spanish, SetupDeepSeek) => "Configura tu clave de API de DeepSeek"
    (SimplifiedChinese, SetupDeepSeek) => "设置 DeepSeek API 密钥"
    (TraditionalChinese, SetupDeepSeek) => "設定 DeepSeek API 金鑰"
    (Japanese, SetupDeepSeek) => "DeepSeek API キーを設定"
    (English, SetupGlm) => "Set up your GLM API key"
    (Spanish, SetupGlm) => "Configura tu clave de API de GLM"
    (SimplifiedChinese, SetupGlm) => "设置 GLM API 密钥"
    (TraditionalChinese, SetupGlm) => "設定 GLM API 金鑰"
    (Japanese, SetupGlm) => "GLM API キーを設定"
    (English, SetupOpenRouter) => "Set up OpenRouter"
    (Spanish, SetupOpenRouter) => "Configura OpenRouter"
    (SimplifiedChinese, SetupOpenRouter) => "设置 OpenRouter"
    (TraditionalChinese, SetupOpenRouter) => "設定 OpenRouter"
    (Japanese, SetupOpenRouter) => "OpenRouter を設定"
    (English, SetupMoonBit365) => "Sign in to MoonBit 365"
    (Spanish, SetupMoonBit365) => "Inicia sesión en MoonBit 365"
    (SimplifiedChinese, SetupMoonBit365) => "登录 MoonBit 365 账号"
    (TraditionalChinese, SetupMoonBit365) => "登入 MoonBit 365 帳號"
    (Japanese, SetupMoonBit365) => "MoonBit 365 にログイン"
    (English, SetupOpenAIOAuth) => "Sign in to ChatGPT"
    (Spanish, SetupOpenAIOAuth) => "Inicia sesión en ChatGPT"
    (SimplifiedChinese, SetupOpenAIOAuth) => "登录 ChatGPT 账号"
    (TraditionalChinese, SetupOpenAIOAuth) => "登入 ChatGPT 帳號"
    (Japanese, SetupOpenAIOAuth) => "ChatGPT にログイン"
    (English, SetupEndpoint) => "Set your endpoint URL"
    (Spanish, SetupEndpoint) => "Configura la URL de tu endpoint"
    (SimplifiedChinese, SetupEndpoint) => "设置端点 URL"
    (TraditionalChinese, SetupEndpoint) => "設定端點 URL"
    (Japanese, SetupEndpoint) => "エンドポイント URL を設定"
    (English, NotNow) => "Not now"
    (Spanish, NotNow) => "Ahora no"
    (SimplifiedChinese, NotNow) => "暂不设置"
    (TraditionalChinese, NotNow) => "暫不設定"
    (Japanese, NotNow) => "後で設定"
    (English, DoneLabel) => "Done"
    (Spanish, DoneLabel) => "Listo"
    (SimplifiedChinese, DoneLabel) => "完成"
    (TraditionalChinese, DoneLabel) => "完成"
    (Japanese, DoneLabel) => "完了"
    (English, DismissLabel) => "Dismiss"
    (Spanish, DismissLabel) => "Descartar"
    (SimplifiedChinese, DismissLabel) => "关闭"
    (TraditionalChinese, DismissLabel) => "關閉"
    (Japanese, DismissLabel) => "閉じる"
    (English, CancelLabel) => "Cancel"
    (Spanish, CancelLabel) => "Cancelar"
    (SimplifiedChinese, CancelLabel) => "取消"
    (TraditionalChinese, CancelLabel) => "取消"
    (Japanese, CancelLabel) => "キャンセル"
    (English, SendLabel) => "Send"
    (Spanish, SendLabel) => "Enviar"
    (SimplifiedChinese, SendLabel) => "发送"
    (TraditionalChinese, SendLabel) => "傳送"
    (Japanese, SendLabel) => "送信"
    (English, ArtifactFollowupDefaultTitle) => "Send follow-up?"
    (Spanish, ArtifactFollowupDefaultTitle) =>
      "¿Enviar pregunta de seguimiento?"
    (SimplifiedChinese, ArtifactFollowupDefaultTitle) => "发送追问？"
    (TraditionalChinese, ArtifactFollowupDefaultTitle) => "傳送追問？"
    (Japanese, ArtifactFollowupDefaultTitle) =>
      "追加の質問を送信しますか？"
    (English, DeleteChatQuestion) => "Permanently delete this chat?"
    (Spanish, DeleteChatQuestion) =>
      "¿Eliminar esta conversación de forma permanente?"
    (SimplifiedChinese, DeleteChatQuestion) => "永久删除此对话？"
    (TraditionalChinese, DeleteChatQuestion) => "永久刪除此對話？"
    (Japanese, DeleteChatQuestion) =>
      "このチャットを完全に削除しますか？"
    (English, DeletePermanently) => "Delete permanently"
    (Spanish, DeletePermanently) => "Eliminar permanentemente"
    (SimplifiedChinese, DeletePermanently) => "永久删除"
    (TraditionalChinese, DeletePermanently) => "永久刪除"
    (Japanese, DeletePermanently) => "完全に削除"
    (English, NoEndpoint) => "Add an endpoint URL to send."
    (Spanish, NoEndpoint) => "Añade una URL de endpoint para enviar."
    (SimplifiedChinese, NoEndpoint) => "请先设置端点 URL。"
    (TraditionalChinese, NoEndpoint) => "請先設定端點 URL。"
    (Japanese, NoEndpoint) =>
      "送信するにはエンドポイント URL を設定してください。"
    (English, NoGlmKey) => "Add a GLM API key to send."
    (Spanish, NoGlmKey) => "Añade una clave de API de GLM para enviar."
    (SimplifiedChinese, NoGlmKey) => "请先设置 GLM API 密钥。"
    (TraditionalChinese, NoGlmKey) => "請先設定 GLM API 金鑰。"
    (Japanese, NoGlmKey) =>
      "送信するには GLM API キーを設定してください。"
    (English, NoOpenRouterKey) => "Add an OpenRouter API key to send."
    (Spanish, NoOpenRouterKey) =>
      "Añade una clave de API de OpenRouter para enviar."
    (SimplifiedChinese, NoOpenRouterKey) =>
      "请先设置 OpenRouter API 密钥。"
    (TraditionalChinese, NoOpenRouterKey) =>
      "請先設定 OpenRouter API 金鑰。"
    (Japanese, NoOpenRouterKey) =>
      "送信するには OpenRouter API キーを設定してください。"
    (English, NoMoonBit365Account) => "Sign in to MoonBit 365 to send."
    (Spanish, NoMoonBit365Account) =>
      "Inicia sesión en MoonBit 365 para enviar."
    (SimplifiedChinese, NoMoonBit365Account) => "请先登录 MoonBit 365。"
    (TraditionalChinese, NoMoonBit365Account) => "請先登入 MoonBit 365。"
    (Japanese, NoMoonBit365Account) =>
      "送信するには MoonBit 365 にログインしてください。"
    (English, NoOpenAIOAuthAccount) => "Sign in with ChatGPT to send."
    (Spanish, NoOpenAIOAuthAccount) => "Inicia sesión con ChatGPT para enviar."
    (SimplifiedChinese, NoOpenAIOAuthAccount) => "请先登录 ChatGPT。"
    (TraditionalChinese, NoOpenAIOAuthAccount) => "請先登入 ChatGPT。"
    (Japanese, NoOpenAIOAuthAccount) =>
      "送信するには ChatGPT にログインしてください。"
    (English, NoDeepSeekKey) => "Add a DeepSeek API key to send."
    (Spanish, NoDeepSeekKey) =>
      "Añade una clave de API de DeepSeek para enviar."
    (SimplifiedChinese, NoDeepSeekKey) => "请先设置 DeepSeek API 密钥。"
    (TraditionalChinese, NoDeepSeekKey) => "請先設定 DeepSeek API 金鑰。"
    (Japanese, NoDeepSeekKey) =>
      "送信するには DeepSeek API キーを設定してください。"
    (English, SubmitFeedback) =>
      "Attaches runtime details. Anyone with the link can view this chat."
    (Spanish, SubmitFeedback) =>
      "Adjunta datos del entorno. Cualquiera con el enlace puede ver el chat."
    (SimplifiedChinese, SubmitFeedback) =>
      "附上运行环境。持链接者可查看完整对话。"
    (TraditionalChinese, SubmitFeedback) =>
      "附上執行環境。持連結者可查看完整對話。"
    (Japanese, SubmitFeedback) =>
      "実行環境を添付します。リンクを知っている人は全履歴を閲覧できます。"
    (English, CompactContext) =>
      "Summarize and shrink this conversation's context"
    (Spanish, CompactContext) =>
      "Resumir y reducir el contexto de esta conversación"
    (SimplifiedChinese, CompactContext) =>
      "总结并压缩此对话的上下文"
    (TraditionalChinese, CompactContext) =>
      "總結並壓縮此對話的上下文"
    (Japanese, CompactContext) =>
      "このチャットのコンテキストを要約・圧縮"
    (English, ShellTerminalUnavailable) =>
      "Workspace isn't ready; terminal couldn't open and command didn't run."
    (Spanish, ShellTerminalUnavailable) =>
      "El espacio de trabajo no está listo; no se abrió el terminal ni se ejecutó el comando."
    (SimplifiedChinese, ShellTerminalUnavailable) =>
      "工作区未就绪，无法打开终端，命令未运行。"
    (TraditionalChinese, ShellTerminalUnavailable) =>
      "工作區未就緒，無法開啟終端機，命令未執行。"
    (Japanese, ShellTerminalUnavailable) =>
      "ワークスペース未準備のためターミナルを開けず、コマンドは実行されませんでした。"
    (English, ShellNotSupported) =>
      "Shell commands are not available on this device."
    (Spanish, ShellNotSupported) =>
      "Los comandos de terminal no están disponibles en este dispositivo."
    (SimplifiedChinese, ShellNotSupported) =>
      "当前设备不支持运行终端命令。"
    (TraditionalChinese, ShellNotSupported) =>
      "目前裝置不支援執行終端機命令。"
    (Japanese, ShellNotSupported) =>
      "このデバイスではターミナルコマンドを実行できません。"
    (English, ShellWorktreeFailed) =>
      "Couldn’t create the worktree, so the command did not run: "
    (Spanish, ShellWorktreeFailed) =>
      "No se pudo crear el worktree, así que el comando no se ejecutó: "
    (SimplifiedChinese, ShellWorktreeFailed) =>
      "无法创建工作树，命令尚未运行："
    (TraditionalChinese, ShellWorktreeFailed) =>
      "無法建立工作樹，命令尚未執行："
    (Japanese, ShellWorktreeFailed) =>
      "ワークツリーを作成できないため、コマンドは実行されていません："
    (English, SetGoal) => "Set or clear this conversation's standing goal"
    (Spanish, SetGoal) =>
      "Establecer o borrar el objetivo permanente de esta conversación"
    (SimplifiedChinese, SetGoal) => "设置或清除此对话的长期目标"
    (TraditionalChinese, SetGoal) => "設定或清除此對話的長期目標"
    (Japanese, SetGoal) =>
      "このチャットの継続的な目標を設定・解除"
    (English, SimplifyProject) =>
      "Find safe simplifications and open a pull request per package — uses many tokens"
    (Spanish, SimplifyProject) =>
      "Buscar simplificaciones seguras y abrir un pull request por paquete; consume muchos tokens"
    (SimplifiedChinese, SimplifyProject) =>
      "查找安全的简化并为每个包创建一个拉取请求（消耗大量 token）"
    (TraditionalChinese, SimplifyProject) =>
      "尋找安全的簡化並為每個套件建立一個提取請求（耗用大量 token）"
    (Japanese, SimplifyProject) =>
      "安全な簡略化を探し、パッケージごとにプルリクエストを作成（トークンを大量に消費）"
    (English, ShrinkApi) =>
      "Shrink the public API to a fixed point, one stacked pull request per round — uses many tokens"
    (Spanish, ShrinkApi) =>
      "Reducir la API pública hasta un punto fijo, un pull request apilado por ronda; consume muchos tokens"
    (SimplifiedChinese, ShrinkApi) =>
      "将公共 API 收缩到不动点，每轮一个堆叠的拉取请求（消耗大量 token）"
    (TraditionalChinese, ShrinkApi) =>
      "將公開 API 縮減到不動點，每輪一個堆疊的提取請求（耗用大量 token）"
    (Japanese, ShrinkApi) =>
      "公開 API を不動点まで縮小し、ラウンドごとに積み重ねたプルリクエストを作成（トークンを大量に消費）"
    (English, DreamConsolidate) =>
      "Consolidate recent sessions into project memory (MEMORY.md) and reusable skills"
    (Spanish, DreamConsolidate) =>
      "Consolidar sesiones recientes en la memoria del proyecto (MEMORY.md) y skills reutilizables"
    (SimplifiedChinese, DreamConsolidate) =>
      "整理历史会话，自动沉淀并精简项目记忆（MEMORY.md）与可复用技能（Skills）"
    (TraditionalChinese, DreamConsolidate) =>
      "整理歷史會話，自動沉澱並精簡專案記憶（MEMORY.md）與可複用技能（Skills）"
    (Japanese, DreamConsolidate) =>
      "最近のセッションを整理し、プロジェクトメモリ（MEMORY.md）や再利用可能なスキルに定着"
    (English, ContinuePrompt) =>
      "Continue the task from the checkpoint summary. Do not redo finished work; take the next step."
    (Spanish, ContinuePrompt) =>
      "Continúa la tarea desde el resumen del punto de control. No repitas el trabajo ya hecho; pasa al siguiente paso."
    (SimplifiedChinese, ContinuePrompt) =>
      "继续完成这个任务：从检查点摘要接着做，不要重做已完成的工作，直接进行下一步。"
    (TraditionalChinese, ContinuePrompt) =>
      "繼續完成這個任務：從檢查點摘要接著做，不要重做已完成的工作，直接進行下一步。"
    (Japanese, ContinuePrompt) =>
      "タスクを続けてください。チェックポイントの要約から再開し、完了済みの作業はやり直さず、次の手順に進んでください。"
    (English, UltraReview) =>
      "Parallel multi-lens review of your changes — uses many tokens"
    (Spanish, UltraReview) =>
      "Revisar tus cambios con revisores en paralelo; consume muchos tokens"
    (SimplifiedChinese, UltraReview) =>
      "用多个并行审阅者审查你的改动（消耗大量 token）"
    (TraditionalChinese, UltraReview) =>
      "用多個平行審閱者審查你的變更（耗用大量 token）"
    (Japanese, UltraReview) =>
      "複数のレビュアーが並行して変更をレビュー（トークンを大量に消費）"
    (English, GoalPlaceholder) =>
      "Standing goal for this chat — Enter to set, Esc to cancel."
    (Spanish, GoalPlaceholder) =>
      "Objetivo permanente del chat: Enter guarda, Esc cancela."
    (SimplifiedChinese, GoalPlaceholder) =>
      "此对话的长期目标（Enter 设置，Esc 取消）"
    (TraditionalChinese, GoalPlaceholder) =>
      "此對話的長期目標（Enter 設定，Esc 取消）"
    (Japanese, GoalPlaceholder) =>
      "このチャットの継続目標（Enter で設定、Esc で取消）"
    (English, EditQueuePlaceholder) =>
      "Edit the queued message — Enter saves it."
    (Spanish, EditQueuePlaceholder) =>
      "Edita el mensaje en cola; Enter lo guarda."
    (SimplifiedChinese, EditQueuePlaceholder) =>
      "编辑已排队的消息，按 Enter 保存。"
    (TraditionalChinese, EditQueuePlaceholder) =>
      "編輯已排隊的訊息，按 Enter 儲存。"
    (Japanese, EditQueuePlaceholder) =>
      "待機中のメッセージを編集。Enter で保存。"
    (English, QueuePlaceholder) => "Queue a follow-up for the next turn."
    (Spanish, QueuePlaceholder) =>
      "Añadir un mensaje a la cola para el siguiente turno."
    (SimplifiedChinese, QueuePlaceholder) =>
      "为下一轮任务添加后续消息。"
    (TraditionalChinese, QueuePlaceholder) =>
      "為下一輪任務新增後續訊息。"
    (Japanese, QueuePlaceholder) =>
      "次のターンへの追加メッセージを入力。"
    (English, SteerPlaceholder) =>
      "Steer the running task — joins at the next step."
    (Spanish, SteerPlaceholder) =>
      "Orientar la tarea en curso (se aplica en el siguiente paso)."
    (SimplifiedChinese, SteerPlaceholder) =>
      "引导当前任务（下一步生效）。"
    (TraditionalChinese, SteerPlaceholder) =>
      "引導目前任務（下一步生效）。"
    (Japanese, SteerPlaceholder) =>
      "実行中タスクに指示（次のステップで反映）。"
    (English, AskPlaceholder) => "Ask MoonBit 365"
    (Spanish, AskPlaceholder) => "Pregúntale a MoonBit 365"
    (SimplifiedChinese, AskPlaceholder) => "问问 MoonBit 365"
    (TraditionalChinese, AskPlaceholder) => "問問 MoonBit 365"
    (Japanese, AskPlaceholder) => "MoonBit 365 に聞く"
  }
}
