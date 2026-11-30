// Feature-owned UI messages; both locales are exhaustive.

///|
priv enum ShellMessage {
  NavigationLoading
  NavigationMissing
  NavigationInvalid
  HostIncompatibleNotice
  NavigationRetry
  NewChatLabel
  ArchiveHint
  RestoreHint
  DeleteArchivedHint
  LoadingDevice
  NoDevices
  NoOnlineDevice
  UpdateLabel
  RestartingLabel
  RestartToUpdateLabel
  ArchivedReadOnly
  RestoreBeforeContinue
  RestoreLabel
  ExportConversation
  SubagentTranscripts
  NoSavedSubagents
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
  StatusStarting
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
  InterruptForUpdate
  KeepWorking
  RestartNow
  SetupDeepSeek
  SetupGlm
  SetupOpenRouter
  SetupMoonBit365
  SetupEndpoint
  NotNow
  DismissLabel
  CancelLabel
  DeleteChatQuestion
  DeletePermanently
  NoEndpoint
  NoGlmKey
  NoOpenRouterKey
  NoMoonBit365Account
  NoDeepSeekKey
  SubmitFeedback
  CompactContext
  ShellTerminalUnavailable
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
    (TraditionalChinese, SubagentTranscripts) => "子代理對話記錄"
    (Japanese, SubagentTranscripts) => "サブエージェントの会話履歴"
    (Spanish, SubagentTranscripts) => "Conversaciones de subagentes"
    (English, NoSavedSubagents) => "No saved subagents."
    (SimplifiedChinese, NoSavedSubagents) =>
      "没有已保存的子智能体记录。"
    (TraditionalChinese, NoSavedSubagents) =>
      "沒有已儲存的子代理記錄。"
    (Japanese, NoSavedSubagents) =>
      "保存されたサブエージェントはありません。"
    (Spanish, NoSavedSubagents) => "No hay subagentes guardados."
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
      "This computer runs a MoonBit 365 version this page can't control. Update MoonBit 365 on that computer, then reload this page."
    (Spanish, HostIncompatibleNotice) =>
      "Este equipo ejecuta una versión de MoonBit 365 que esta página no puede controlar. Actualiza MoonBit 365 en ese equipo y vuelve a cargar esta página."
    (SimplifiedChinese, HostIncompatibleNotice) =>
      "这台电脑上的 MoonBit 365 版本无法由此页面控制。请在那台电脑上更新 MoonBit 365，然后重新加载此页面。"
    (TraditionalChinese, HostIncompatibleNotice) =>
      "這台電腦上的 MoonBit 365 版本無法由此頁面控制。請在那台電腦上更新 MoonBit 365，然後重新載入此頁面。"
    (Japanese, HostIncompatibleNotice) =>
      "このコンピュータの MoonBit 365 のバージョンは、このページから操作できません。そのコンピュータで MoonBit 365 を更新してから、このページを再読み込みしてください。"
    (English, NavigationInvalid) => "This page address is invalid."
    (Spanish, NavigationInvalid) =>
      "La dirección de esta página no es válida."
    (SimplifiedChinese, NavigationInvalid) => "页面地址无效。"
    (TraditionalChinese, NavigationInvalid) => "頁面位址無效。"
    (Japanese, NavigationInvalid) =>
      "ページのアドレスが無効です。"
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
      "No devices yet — open MoonBit 365, sign in under Settings → Account, then enable Remote control under Connections → Remote access."
    (Spanish, NoDevices) =>
      "Aún no hay dispositivos; abre MoonBit 365, inicia sesión en Configuración → Cuenta y activa Control remoto en Conexiones → Acceso remoto."
    (SimplifiedChinese, NoDevices) =>
      "尚无设备，请打开 MoonBit 365，在“设置 → 账户”中登录，然后在“连接 → 远程访问”中开启远程控制。"
    (TraditionalChinese, NoDevices) =>
      "尚無裝置，請開啟 MoonBit 365，在「設定 → 帳戶」中登入，然後在「連線 → 遠端存取」中開啟遠端控制。"
    (Japanese, NoDevices) =>
      "デバイスがありません。MoonBit 365 を開き、「設定 → アカウント」でログインしてから、「接続 → リモートアクセス」でリモートコントロールを有効にしてください。"
    (English, NoOnlineDevice) => "No online device — reconnecting…"
    (Spanish, NoOnlineDevice) =>
      "No hay dispositivos en línea; reconectando…"
    (SimplifiedChinese, NoOnlineDevice) =>
      "没有在线设备，正在重新连接…"
    (TraditionalChinese, NoOnlineDevice) =>
      "沒有線上裝置，正在重新連線…"
    (Japanese, NoOnlineDevice) =>
      "オンラインのデバイスがありません。再接続中…"
    (English, UpdateLabel) => "Update"
    (Spanish, UpdateLabel) => "Actualizar"
    (SimplifiedChinese, UpdateLabel) => "更新"
    (TraditionalChinese, UpdateLabel) => "更新"
    (Japanese, UpdateLabel) => "更新"
    (English, RestartingLabel) => "Restarting…"
    (Spanish, RestartingLabel) => "Reiniciando…"
    (SimplifiedChinese, RestartingLabel) => "正在重启…"
    (TraditionalChinese, RestartingLabel) => "正在重啟…"
    (Japanese, RestartingLabel) => "再起動中…"
    (English, RestartToUpdateLabel) => "Restart to update"
    (Spanish, RestartToUpdateLabel) => "Reiniciar para actualizar"
    (SimplifiedChinese, RestartToUpdateLabel) => "重启以更新"
    (TraditionalChinese, RestartToUpdateLabel) => "重啟以更新"
    (Japanese, RestartToUpdateLabel) => "再起動して更新"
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
      "MoonBit 365 works inside a project directory. Add one and its first chat opens here."
    (Spanish, ProjectOnboarding) =>
      "MoonBit 365 trabaja dentro de un directorio de proyecto. Añade uno y su primera conversación se abrirá aquí."
    (SimplifiedChinese, ProjectOnboarding) =>
      "MoonBit 365 在项目目录中工作。添加项目后，首个对话将在此处打开。"
    (TraditionalChinese, ProjectOnboarding) =>
      "MoonBit 365 在專案目錄中工作。新增專案後，首個對話將在此處開啟。"
    (Japanese, ProjectOnboarding) =>
      "MoonBit 365 はプロジェクトのディレクトリで作業します。プロジェクトを追加すると、最初のチャットがここに開きます。"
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
      "当前登录的账户无法访问此设备。"
    (TraditionalChinese, DeviceNotInAccount) =>
      "當前登入的帳戶無法訪問此裝置。"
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
      "Open this page from Remote access in MoonBit 365 so the URL identifies one device."
    (Spanish, DeviceLinkDescription) =>
      "Abre esta página desde Acceso remoto en MoonBit 365 para que la URL identifique un dispositivo."
    (SimplifiedChinese, DeviceLinkDescription) =>
      "请从 MoonBit 365 的“远程访问”中打开此页面，以便通过链接识别设备。"
    (TraditionalChinese, DeviceLinkDescription) =>
      "請從 MoonBit 365 的“遠端存取”中開啟此頁面，以便透過連結識別裝置。"
    (Japanese, DeviceLinkDescription) =>
      "MoonBit 365 の「リモートアクセス」からこのページを開いてください。リンクによってデバイスを識別します。"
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
    (Spanish, StatusReconnecting) => "Reconectando"
    (SimplifiedChinese, StatusReconnecting) => "正在重连"
    (TraditionalChinese, StatusReconnecting) => "正在重新連線"
    (Japanese, StatusReconnecting) => "再接続中"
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
    (English, StatusStarting) => "Starting"
    (Spanish, StatusStarting) => "Iniciando"
    (SimplifiedChinese, StatusStarting) => "正在启动"
    (TraditionalChinese, StatusStarting) => "正在啟動"
    (Japanese, StatusStarting) => "起動中"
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
    (English, InterruptForUpdate) =>
      "A conversation is still running. Restarting the app interrupts it; the transcript so far is saved."
    (Spanish, InterruptForUpdate) =>
      "Hay una conversación en curso. Reiniciar la aplicación la interrumpirá; la transcripción hasta este momento está guardada."
    (SimplifiedChinese, InterruptForUpdate) =>
      "仍有对话正在运行。重启应用会中断运行，已有的对话记录将会保留。"
    (TraditionalChinese, InterruptForUpdate) =>
      "仍有對話正在執行。重啟應用會中斷執行，已有的對話記錄將會保留。"
    (Japanese, InterruptForUpdate) =>
      "実行中のチャットがあります。アプリを再起動すると実行が中断されますが、既存のチャット履歴は保持されます。"
    (English, KeepWorking) => "Keep working"
    (Spanish, KeepWorking) => "Seguir trabajando"
    (SimplifiedChinese, KeepWorking) => "继续工作"
    (TraditionalChinese, KeepWorking) => "繼續工作"
    (Japanese, KeepWorking) => "作業を続行"
    (English, RestartNow) => "Restart now"
    (Spanish, RestartNow) => "Reiniciar ahora"
    (SimplifiedChinese, RestartNow) => "立即重启"
    (TraditionalChinese, RestartNow) => "立即重啟"
    (Japanese, RestartNow) => "今すぐ再起動"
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
    (English, NoEndpoint) => "No endpoint URL configured — Send is disabled."
    (Spanish, NoEndpoint) =>
      "No hay una URL de endpoint configurada; Enviar está deshabilitado."
    (SimplifiedChinese, NoEndpoint) =>
      "尚未设置端点 URL，无法发送。"
    (TraditionalChinese, NoEndpoint) =>
      "尚未設定端點 URL，無法傳送。"
    (Japanese, NoEndpoint) =>
      "エンドポイント URL が未設定のため送信できません。"
    (English, NoGlmKey) => "No GLM API key configured — Send is disabled."
    (Spanish, NoGlmKey) =>
      "No hay una clave de API de GLM configurada; Enviar está deshabilitado."
    (SimplifiedChinese, NoGlmKey) =>
      "尚未设置 GLM API 密钥，无法发送。"
    (TraditionalChinese, NoGlmKey) =>
      "尚未設定 GLM API 金鑰，無法傳送。"
    (Japanese, NoGlmKey) =>
      "GLM API キーが未設定のため送信できません。"
    (English, NoOpenRouterKey) =>
      "No OpenRouter API key configured — Send is disabled."
    (Spanish, NoOpenRouterKey) =>
      "No hay una clave de API de OpenRouter configurada; Enviar está deshabilitado."
    (SimplifiedChinese, NoOpenRouterKey) =>
      "尚未设置 OpenRouter API 密钥，无法发送。"
    (TraditionalChinese, NoOpenRouterKey) =>
      "尚未設定 OpenRouter API 金鑰，無法傳送。"
    (Japanese, NoOpenRouterKey) =>
      "OpenRouter API キーが未設定のため送信できません。"
    (English, NoMoonBit365Account) =>
      "Not signed in to MoonBit 365 — Send is disabled."
    (Spanish, NoMoonBit365Account) =>
      "No has iniciado sesión en MoonBit 365; Enviar está deshabilitado."
    (SimplifiedChinese, NoMoonBit365Account) =>
      "尚未登录 MoonBit 365 账号，无法发送。"
    (TraditionalChinese, NoMoonBit365Account) =>
      "尚未登入 MoonBit 365 帳號，無法傳送。"
    (Japanese, NoMoonBit365Account) =>
      "MoonBit 365 にログインしていないため送信できません。"
    (English, NoDeepSeekKey) =>
      "No DeepSeek API key configured — Send is disabled."
    (Spanish, NoDeepSeekKey) =>
      "No hay una clave de API de DeepSeek configurada; Enviar está deshabilitado."
    (SimplifiedChinese, NoDeepSeekKey) =>
      "尚未设置 DeepSeek API 密钥，无法发送。"
    (TraditionalChinese, NoDeepSeekKey) =>
      "尚未設定 DeepSeek API 金鑰，無法傳送。"
    (Japanese, NoDeepSeekKey) =>
      "DeepSeek API キーが未設定のため送信できません。"
    (English, SubmitFeedback) =>
      "Include runtime environment details. Anyone with the link can read the full conversation."
    (Spanish, SubmitFeedback) =>
      "Adjunta los datos del entorno de ejecución. Cualquiera con el enlace puede leer la conversación completa."
    (SimplifiedChinese, SubmitFeedback) =>
      "附上运行环境。持链接者可查看完整对话。"
    (TraditionalChinese, SubmitFeedback) =>
      "附上執行環境。持連結者可查看完整對話。"
    (Japanese, SubmitFeedback) =>
      "実行環境の情報を添付します。リンクを知っている人は誰でも会話の全履歴を閲覧できます。"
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
      "Couldn’t open a terminal for this command: the workspace isn’t ready yet. The command did not run."
    (Spanish, ShellTerminalUnavailable) =>
      "No se pudo abrir un terminal para este comando: el espacio de trabajo aún no está listo. El comando no se ejecutó."
    (SimplifiedChinese, ShellTerminalUnavailable) =>
      "无法为此命令打开终端：工作区尚未就绪。命令尚未运行。"
    (TraditionalChinese, ShellTerminalUnavailable) =>
      "無法為此命令開啟終端機：工作區尚未就緒。命令尚未執行。"
    (Japanese, ShellTerminalUnavailable) =>
      "このコマンド用のターミナルを開けません：ワークスペースの準備ができていません。コマンドは実行されていません。"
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
      "Describe the standing goal for this conversation — Enter sets it, Esc cancels."
    (Spanish, GoalPlaceholder) =>
      "Describe el objetivo permanente de esta conversación; Enter lo establece y Esc cancela."
    (SimplifiedChinese, GoalPlaceholder) =>
      "描述此对话的长期目标，按 Enter 设置，按 Esc 取消。"
    (TraditionalChinese, GoalPlaceholder) =>
      "描述此對話的長期目標，按 Enter 設定，按 Esc 取消。"
    (Japanese, GoalPlaceholder) =>
      "このチャットの継続的な目標を入力。Enter で設定、Esc でキャンセル。"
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
      "Steer the running task — your message joins it at the next step."
    (Spanish, SteerPlaceholder) =>
      "Orientar la tarea en curso: tu mensaje se incorporará en el siguiente paso."
    (SimplifiedChinese, SteerPlaceholder) =>
      "引导正在运行的任务，消息将在下一步加入。"
    (TraditionalChinese, SteerPlaceholder) =>
      "引導正在執行的任務，訊息將在下一步加入。"
    (Japanese, SteerPlaceholder) =>
      "実行中のタスクに指示します。メッセージは次のステップで追加されます。"
    (English, AskPlaceholder) =>
      "Ask MoonBit 365 to inspect, edit, or explain this workspace."
    (Spanish, AskPlaceholder) =>
      "Pide a MoonBit 365 que examine, edite o explique este espacio de trabajo."
    (SimplifiedChinese, AskPlaceholder) =>
      "让 MoonBit 365 检查、编辑或解释此工作区。"
    (TraditionalChinese, AskPlaceholder) =>
      "讓 MoonBit 365 檢查、編輯或解釋此工作區。"
    (Japanese, AskPlaceholder) =>
      "このワークスペースの調査・編集・説明を MoonBit 365 に依頼。"
  }
}
