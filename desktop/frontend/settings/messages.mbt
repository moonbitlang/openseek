// Feature-owned UI messages; all built-in languages are exhaustive.

///|
/// Settings-page messages, kept independent of the application model.
pub(all) enum Message {
  DevicePageDescription(String, String)
  RegisterServer(String)
  UpdateTo(String)
  DownloadUpdate(String)
  RestartToInstall(String)
  CannotInstallUpdate(String)
  InstallInterrupted(String)
  RestartingVersion(String)
  DownloadProgress(String, Int32, Int64, Int64)
  DownloadBytes(String, Int64)
  DownloadVersion(String)
  Status
  Account
  SignOut
  SignOutDescription
  Devices
  DeviceOffline
  RemoveDevice
  RemovingDevice
  RemoveDeviceWarning
  DeviceIncompatible
  NoDevices
  LoadingDevices
  SignIn
  SignInChatGPT
  CodexAccountDescription
  SignInPage
  Open
  CancelSignIn
  FinishSignIn
  Configuration
  OpenConfig
  ConfigDescription
  RemoteCodex
  RefreshAccount
  RemoteCodexDescription
  LocalApiFallback
  OpenLocalApiSettings
  LocalApiFallbackDescription
  RemoteControl
  LocalConsole
  LocalConsoleDescription
  HelpImproveSeekMoon
  ContentImprovementDescription
  PushNotifications
  PushNotificationsDescription
  PushNotificationsBlocked
  SendTestNotification
  TestNotificationSent
  PreferencesReadFailed(String)
  PreferencesSaveFailed(String)
  CheckingSignIn
  EnvironmentRelay
  OnlineRelay
  ConnectingRelay
  SignedInAs
  Disconnect
  ThisMachine
  DevicePage
  RegisterRelay
  WaitingBrowser
  ConnectGitHub
  Cancel
  Problem
  CheckingUpdate
  UpToDate
  DeepseekHint
  MoonBit365Hint
  GlmHint
  OpenRouterHint
  CustomHint
  DeepseekStepOne
  MoonBit365StepOne
  MoonBit365StepTwo
  CreateKey
  DeepseekPasteKey
  GlmStepOne
  GlmPasteKey
  OpenRouterStepOne
  OpenRouterPasteKey
  StartEndpoint
  EnterEndpoint
  OptionalEndpointKey
  OwnProviderDescription
  DeepseekKeysLink
  GlmKeysLink
  ApiEndpoint
  DeepseekOfficial
  MoonBit365AccountSignIn
  MoonBit365AccountSignedIn
  MoonBit365AccountDescription
  GlmOfficial
  CustomUrl
  EndpointUrl
  EndpointUrlDescription
  DeepseekApiKey
  GlmApiKey
  OpenRouterApiKey
  CustomApiKey
  SavedKey
  ApiKey
  TestConnection
  TestingConnection
  ConnectionSuccessful
  SaveApiKey
  KeyStorageDescription
  Balance
  Quota
  CheckingBalance
  BalanceExhausted
  QuotaLimitReached
  QuotaDisabled
  QuotaUnlimited
  QuotaPeriodFiveHour
  QuotaPeriodWeekly
  QuotaPeriodMonthly
  QuotaPeriodTotal
  QuotaAvailableCredits(String)
  QuotaAvailableCreditsWithExpiry(String, String)
  OpenRouterBalanceDescription
  OpenRouterUncapped
  LowBalanceNotice(String, String)
  ExhaustedBalanceNotice(String)
  QuotaDisabledNotice
  LowCreditsNotice(String)
  ExhaustedCreditsNotice
  LowQuotaNotice(String, String)
  ExhaustedQuotaNotice(String)
  ViewBalance
  Language
  LanguageDescription
  System
  Settings
  Preferences
  General
  Appearance
  Remote
  Data
  AccountTitle
  AccountDescription
  SignedIn
  LanguageBehavior
  Notifications
  UpdatesDiagnostics
  ThemeTypography
  WorkspaceLayout
  ApiModels
  AgentBehavior
  Privacy
  RemoteAccessSignInRequired
  SshHosts
  Interface
  TranscriptView
  TranscriptViewDescription
  SidebarLayout
  SidebarLayoutDescription
  ProjectOverview
  ProjectFocus
  RecentConversations
  MinimalView
  DetailView
  Engine
  MaxSteps
  MaxStepsDescription
  Followup
  Steer
  Queue
  FollowupDescription
  Theme
  Light
  Dark
  ThemeDescription
  FontSize
  FontSizeDescription
  NotificationCorner
  BottomRight
  BottomLeft
  TopRight
  TopLeft
  NotificationDescription
  FileTreeLayout
  RightSidebar
  BottomPanel
  FileTreeDescription
  FpsOverlay
  On
  Off
  FpsDescription
  RemoteAccess
  AppUpdates
  CheckUpdates
  LoadingSettings
  DeepseekKey
  GlmKey
  OpenRouterKey
  CustomEndpoint
  DesktopAppVersion(String)
  EngineVersion
  LanguageStorageFailed(String)
  NoCustomModels
  ModelId
  ModelIdHint
  ModelIdDuplicate
  ModelName
  ModelNameHint
  ModelContextWindow
  ModelContextWindowHint
  ModelContextWindowInvalid
  AddModel
  SaveModel
  EditModel
  DeleteModel
  ModelDeletedNotice
  ModelNotOnEndpointNotice
  ModelNotOnEndpointLabel
  CustomModelsMissingNotice
}

///|
/// Render one Settings message in a built-in language.
///
/// ```mbt check
/// test {
///   assert_eq(@settings.text(@i18n.SimplifiedChinese, Language), "语言")
///   assert_eq(@settings.text(@i18n.English, Language), "Language")
/// }
/// ```
pub fn text(locale : @i18n.Locale, message : Message) -> String {
  match (locale, message) {
    (English, Appearance) => "Appearance"
    (Spanish, Appearance) => "Apariencia"
    (SimplifiedChinese, Appearance) => "外观"
    (TraditionalChinese, Appearance) => "外觀"
    (Japanese, Appearance) => "外観"
    (English, Remote) => "Remote"
    (Spanish, Remote) => "Remoto"
    (SimplifiedChinese, Remote) => "远程"
    (TraditionalChinese, Remote) => "遠端"
    (Japanese, Remote) => "リモート"
    (English, Data) => "Data"
    (Spanish, Data) => "Datos"
    (SimplifiedChinese, Data) => "数据"
    (TraditionalChinese, Data) => "資料"
    (Japanese, Data) => "データ"
    (English, AccountTitle) => "MoonBit 365 account"
    (Spanish, AccountTitle) => "Cuenta de MoonBit 365"
    (SimplifiedChinese, AccountTitle) => "MoonBit 365 账号"
    (TraditionalChinese, AccountTitle) => "MoonBit 365 帳號"
    (Japanese, AccountTitle) => "MoonBit 365 アカウント"
    (English, AccountDescription) =>
      "Sign in for remote access, cloud sync, and cloud MCP."
    (Spanish, AccountDescription) =>
      "Inicia sesión para usar el acceso remoto, la sincronización en la nube y MCP en la nube."
    (SimplifiedChinese, AccountDescription) =>
      "登录后可使用远程访问、云端同步与云端 MCP。"
    (TraditionalChinese, AccountDescription) =>
      "登入後可使用遠端存取、雲端同步與雲端 MCP。"
    (Japanese, AccountDescription) =>
      "ログインすると、リモートアクセス、クラウド同期、クラウド MCP を利用できます。"
    (English, SignedIn) => "Signed in"
    (Spanish, SignedIn) => "Sesión iniciada"
    (SimplifiedChinese, SignedIn) => "已登录"
    (TraditionalChinese, SignedIn) => "已登入"
    (Japanese, SignedIn) => "ログイン済み"
    (English, LanguageBehavior) => "Language & Behavior"
    (Spanish, LanguageBehavior) => "Idioma y comportamiento"
    (SimplifiedChinese, LanguageBehavior) => "语言与交互"
    (TraditionalChinese, LanguageBehavior) => "語言與互動"
    (Japanese, LanguageBehavior) => "言語と操作"
    (English, Notifications) => "Notifications"
    (Spanish, Notifications) => "Notificaciones"
    (SimplifiedChinese, Notifications) => "通知"
    (TraditionalChinese, Notifications) => "通知"
    (Japanese, Notifications) => "通知"
    (English, UpdatesDiagnostics) => "Updates & Diagnostics"
    (Spanish, UpdatesDiagnostics) => "Actualizaciones y diagnóstico"
    (SimplifiedChinese, UpdatesDiagnostics) => "更新与诊断"
    (TraditionalChinese, UpdatesDiagnostics) => "更新與診斷"
    (Japanese, UpdatesDiagnostics) => "更新と診断"
    (English, ThemeTypography) => "Theme & Typography"
    (Spanish, ThemeTypography) => "Tema y tipografía"
    (SimplifiedChinese, ThemeTypography) => "主题与字体"
    (TraditionalChinese, ThemeTypography) => "主題與字型"
    (Japanese, ThemeTypography) => "テーマとフォント"
    (English, WorkspaceLayout) => "Workspace Layout"
    (Spanish, WorkspaceLayout) => "Diseño del espacio de trabajo"
    (SimplifiedChinese, WorkspaceLayout) => "工作区布局"
    (TraditionalChinese, WorkspaceLayout) => "工作區版面"
    (Japanese, WorkspaceLayout) => "ワークスペースのレイアウト"
    (English, ApiModels) => "API & Models"
    (Spanish, ApiModels) => "API y modelos"
    (SimplifiedChinese, ApiModels) => "API 与模型"
    (TraditionalChinese, ApiModels) => "API 與模型"
    (Japanese, ApiModels) => "API とモデル"
    (English, AgentBehavior) => "Agent Behavior"
    (Spanish, AgentBehavior) => "Comportamiento del agente"
    (SimplifiedChinese, AgentBehavior) => "引擎行为"
    (TraditionalChinese, AgentBehavior) => "引擎行為"
    (Japanese, AgentBehavior) => "エージェントの動作"
    (English, Privacy) => "Privacy"
    (Spanish, Privacy) => "Privacidad"
    (SimplifiedChinese, Privacy) => "隐私"
    (TraditionalChinese, Privacy) => "隱私"
    (Japanese, Privacy) => "プライバシー"
    (English, General) => "General"
    (Spanish, General) => "General"
    (SimplifiedChinese, General) => "通用"
    (TraditionalChinese, General) => "一般"
    (Japanese, General) => "一般"
    (English, RemoteAccessSignInRequired) =>
      "Sign in to access this computer remotely from other devices."
    (Spanish, RemoteAccessSignInRequired) =>
      "Inicia sesión para acceder a este equipo de forma remota desde otros dispositivos."
    (SimplifiedChinese, RemoteAccessSignInRequired) =>
      "登录后即可从其他设备远程访问此电脑。"
    (TraditionalChinese, RemoteAccessSignInRequired) =>
      "登入後即可從其他裝置遠端存取此電腦。"
    (Japanese, RemoteAccessSignInRequired) =>
      "他のデバイスからこのコンピューターにリモートアクセスするには、ログインしてください。"
    (English, SshHosts) => "SSH hosts"
    (Spanish, SshHosts) => "Hosts SSH"
    (SimplifiedChinese, SshHosts) => "SSH 主机"
    (TraditionalChinese, SshHosts) => "SSH 主機"
    (Japanese, SshHosts) => "SSH ホスト"
    (English, HelpImproveSeekMoon) => "Help improve MoonBit 365"
    (Spanish, HelpImproveSeekMoon) => "Ayudar a mejorar MoonBit 365"
    (SimplifiedChinese, HelpImproveSeekMoon) => "帮助改进 MoonBit 365"
    (TraditionalChinese, HelpImproveSeekMoon) => "協助改進 MoonBit 365"
    (Japanese, HelpImproveSeekMoon) => "MoonBit 365 の改善に協力する"
    (English, ContentImprovementDescription) =>
      "Allow Cloud conversations to help improve models and tools. Turning this off keeps your history intact; MoonBit 365 API provider requests are still uploaded."
    (Spanish, ContentImprovementDescription) =>
      "Permite usar las conversaciones en la nube para mejorar modelos y herramientas. Desactivarlo conserva tu historial; las solicitudes al proveedor de API MoonBit 365 se siguen subiendo."
    (SimplifiedChinese, ContentImprovementDescription) =>
      "允许使用云端对话改进模型与工具，关闭不影响现有记录。仅针对云端对话；使用 MoonBit 365 API 服务商时数据仍会上传。"
    (TraditionalChinese, ContentImprovementDescription) =>
      "允許使用雲端對話改進模型與工具，關閉不影響現有記錄。僅針對雲端對話；使用 MoonBit 365 API 服務商時資料仍會上傳。"
    (Japanese, ContentImprovementDescription) =>
      "クラウドの会話をモデルやツールの改善に使用することを許可します。オフにしても履歴は保持されます。MoonBit 365 API プロバイダーへのリクエストは引き続きアップロードされます。"
    (English, PushNotifications) => "Browser notifications"
    (Spanish, PushNotifications) => "Notificaciones del navegador"
    (SimplifiedChinese, PushNotifications) => "浏览器通知"
    (TraditionalChinese, PushNotifications) => "瀏覽器通知"
    (Japanese, PushNotifications) => "ブラウザー通知"
    (English, PushNotificationsDescription) =>
      "Send browser alerts when a task finishes or needs approval."
    (Spanish, PushNotificationsDescription) =>
      "Envía avisos del navegador cuando una tarea termine o necesite aprobación."
    (SimplifiedChinese, PushNotificationsDescription) =>
      "任务完成或需要确认时发送浏览器通知。"
    (TraditionalChinese, PushNotificationsDescription) =>
      "任務完成或需要確認時傳送瀏覽器通知。"
    (Japanese, PushNotificationsDescription) =>
      "タスクが完了したときや承認が必要なときに、ブラウザー通知を送信します。"
    (English, PushNotificationsBlocked) =>
      "Notifications are blocked in browser settings"
    (Spanish, PushNotificationsBlocked) =>
      "Las notificaciones están bloqueadas en el navegador"
    (SimplifiedChinese, PushNotificationsBlocked) =>
      "通知已在浏览器设置中被阻止"
    (TraditionalChinese, PushNotificationsBlocked) =>
      "通知已在瀏覽器設定中被封鎖"
    (Japanese, PushNotificationsBlocked) =>
      "通知はブラウザの設定でブロックされています"
    (English, SendTestNotification) => "Send test"
    (Spanish, SendTestNotification) => "Enviar prueba"
    (SimplifiedChinese, SendTestNotification) => "发送测试"
    (TraditionalChinese, SendTestNotification) => "傳送測試"
    (Japanese, SendTestNotification) => "テスト送信"
    (English, TestNotificationSent) =>
      "Test sent. When this tab is active, your OS may deliver it silently to Notification Center."
    (Spanish, TestNotificationSent) =>
      "Prueba enviada. Cuando esta pestaña está activa, el sistema puede enviarla directamente al centro de notificaciones sin mostrar un aviso."
    (SimplifiedChinese, TestNotificationSent) =>
      "已发送测试通知。当前页面在前台时，系统可能会直接收入通知中心而不弹横幅。"
    (TraditionalChinese, TestNotificationSent) =>
      "已傳送測試通知。目前頁面在前景時，系統可能會直接收入通知中心而不顯示橫幅。"
    (Japanese, TestNotificationSent) =>
      "テスト通知を送信しました。このタブがアクティブな場合、OS がバナーを表示せずに通知センターへ直接届けることがあります。"
    (English, PreferencesReadFailed(error)) =>
      "Could not load account preferences: \{error}"
    (Spanish, PreferencesReadFailed(error)) =>
      "No se pudieron cargar las preferencias de la cuenta: \{error}"
    (SimplifiedChinese, PreferencesReadFailed(error)) =>
      "无法读取账号偏好设置：\{error}"
    (TraditionalChinese, PreferencesReadFailed(error)) =>
      "無法讀取帳號偏好設定：\{error}"
    (Japanese, PreferencesReadFailed(error)) =>
      "アカウント設定を読み込めませんでした：\{error}"
    (English, PreferencesSaveFailed(error)) =>
      "Could not save account preferences: \{error}"
    (Spanish, PreferencesSaveFailed(error)) =>
      "No se pudieron guardar las preferencias de la cuenta: \{error}"
    (SimplifiedChinese, PreferencesSaveFailed(error)) =>
      "无法保存账号偏好设置：\{error}"
    (TraditionalChinese, PreferencesSaveFailed(error)) =>
      "無法儲存帳號偏好設定：\{error}"
    (Japanese, PreferencesSaveFailed(error)) =>
      "アカウント設定を保存できませんでした：\{error}"
    (English, DevicePageDescription(name, url)) =>
      "\{name} · Open \{url} in a signed-in browser."
    (Spanish, DevicePageDescription(name, url)) =>
      "\{name} · Abre \{url} en un navegador con la sesión iniciada."
    (SimplifiedChinese, DevicePageDescription(name, url)) =>
      "\{name} · 在已登录的浏览器中打开 \{url}。"
    (TraditionalChinese, DevicePageDescription(name, url)) =>
      "\{name} · 在已登入的瀏覽器中開啟 \{url}。"
    (Japanese, DevicePageDescription(name, url)) =>
      "\{name} · ログイン済みのブラウザーで \{url} を開いてください。"
    (English, RegisterServer(server)) =>
      "Registers this computer at \{server} so your browser can drive it."
    (Spanish, RegisterServer(server)) =>
      "Registra este equipo en \{server} para controlarlo desde el navegador."
    (SimplifiedChinese, RegisterServer(server)) =>
      "将此电脑注册到 \{server}，以便通过浏览器远程控制。"
    (TraditionalChinese, RegisterServer(server)) =>
      "將此電腦註冊到 \{server}，以便透過瀏覽器遠端控制。"
    (Japanese, RegisterServer(server)) =>
      "このデバイスを \{server} に登録し、ブラウザーからリモート操作できるようにします。"
    (English, UpdateTo(version)) => "Update to \{version}"
    (Spanish, UpdateTo(version)) => "Actualizar a \{version}"
    (SimplifiedChinese, UpdateTo(version)) => "更新至 \{version}"
    (TraditionalChinese, UpdateTo(version)) => "更新至 \{version}"
    (Japanese, UpdateTo(version)) => "\{version} に更新"
    (English, DownloadUpdate(version)) => "Download \{version}"
    (Spanish, DownloadUpdate(version)) => "Descargar \{version}"
    (SimplifiedChinese, DownloadUpdate(version)) => "下载 \{version}"
    (TraditionalChinese, DownloadUpdate(version)) => "下載 \{version}"
    (Japanese, DownloadUpdate(version)) => "\{version} をダウンロード"
    (English, RestartToInstall(version)) => "Restart to install \{version}"
    (Spanish, RestartToInstall(version)) => "Reiniciar para instalar \{version}"
    (SimplifiedChinese, RestartToInstall(version)) =>
      "重启以安装 \{version}"
    (TraditionalChinese, RestartToInstall(version)) =>
      "重啟以安裝 \{version}"
    (Japanese, RestartToInstall(version)) =>
      "再起動して \{version} をインストール"
    (English, InstallInterrupted(version)) =>
      "The update to \{version} did not finish. You can retry it."
    (Spanish, InstallInterrupted(version)) =>
      "La actualización a \{version} no terminó. Puedes volver a intentarlo."
    (SimplifiedChinese, InstallInterrupted(version)) =>
      "更新到 \{version} 未完成，可以重试。"
    (TraditionalChinese, InstallInterrupted(version)) =>
      "更新至 \{version} 未完成，可以重試。"
    (Japanese, InstallInterrupted(version)) =>
      "\{version} への更新が完了しませんでした。もう一度お試しください。"
    (English, CannotInstallUpdate(version)) =>
      "\{version} is available, but this build cannot install updates."
    (Spanish, CannotInstallUpdate(version)) =>
      "\{version} está disponible, pero esta compilación no puede instalar actualizaciones."
    (SimplifiedChinese, CannotInstallUpdate(version)) =>
      "发现新版本 \{version}，但当前构建无法安装更新。"
    (TraditionalChinese, CannotInstallUpdate(version)) =>
      "發現新版本 \{version}，但目前組建無法安裝更新。"
    (Japanese, CannotInstallUpdate(version)) =>
      "新しいバージョン \{version} がありますが、このビルドでは更新をインストールできません。"
    (English, RestartingVersion(version)) => "Restarting into \{version}…"
    (Spanish, RestartingVersion(version)) => "Reiniciando en \{version}…"
    (SimplifiedChinese, RestartingVersion(version)) =>
      "正在重启以使用 \{version}…"
    (TraditionalChinese, RestartingVersion(version)) =>
      "正在重啟以使用 \{version}…"
    (Japanese, RestartingVersion(version)) =>
      "\{version} を使用するために再起動中…"
    (English, DownloadProgress(version, percent, downloaded, total)) =>
      "Downloading \{version}… \{percent}% (\{downloaded} / \{total} MB)"
    (Spanish, DownloadProgress(version, percent, downloaded, total)) =>
      "Descargando \{version}… \{percent}% (\{downloaded} / \{total} MB)"
    (SimplifiedChinese, DownloadProgress(version, percent, downloaded, total)) =>
      "正在下载 \{version}… \{percent}%（\{downloaded} / \{total} MB）"
    (TraditionalChinese, DownloadProgress(version, percent, downloaded, total)) =>
      "正在下載 \{version}… \{percent}%（\{downloaded} / \{total} MB）"
    (Japanese, DownloadProgress(version, percent, downloaded, total)) =>
      "\{version} をダウンロード中… \{percent}%（\{downloaded} / \{total} MB）"
    (English, DownloadBytes(version, downloaded)) =>
      "Downloading \{version}… \{downloaded} MB"
    (Spanish, DownloadBytes(version, downloaded)) =>
      "Descargando \{version}… \{downloaded} MB"
    (SimplifiedChinese, DownloadBytes(version, downloaded)) =>
      "正在下载 \{version}… \{downloaded} MB"
    (TraditionalChinese, DownloadBytes(version, downloaded)) =>
      "正在下載 \{version}… \{downloaded} MB"
    (Japanese, DownloadBytes(version, downloaded)) =>
      "\{version} をダウンロード中… \{downloaded} MB"
    (English, DownloadVersion(version)) => "Downloading \{version}…"
    (Spanish, DownloadVersion(version)) => "Descargando \{version}…"
    (SimplifiedChinese, DownloadVersion(version)) =>
      "正在下载 \{version}…"
    (TraditionalChinese, DownloadVersion(version)) =>
      "正在下載 \{version}…"
    (Japanese, DownloadVersion(version)) =>
      "\{version} をダウンロード中…"
    (English, Status) => "Status"
    (Spanish, Status) => "Estado"
    (SimplifiedChinese, Status) => "状态"
    (TraditionalChinese, Status) => "狀態"
    (Japanese, Status) => "状態"
    (English, Account) => "Account"
    (Spanish, Account) => "Cuenta"
    (SimplifiedChinese, Account) => "账号"
    (TraditionalChinese, Account) => "帳號"
    (Japanese, Account) => "アカウント"
    (English, SignOut) => "Sign out"
    (Spanish, SignOut) => "Cerrar sesión"
    (SimplifiedChinese, SignOut) => "退出登录"
    (TraditionalChinese, SignOut) => "退出登入"
    (Japanese, SignOut) => "ログアウト"
    (English, SignOutDescription) =>
      "Removes the ChatGPT credentials used by Codex on this computer."
    (Spanish, SignOutDescription) =>
      "Elimina las credenciales de ChatGPT que usa Codex en este equipo."
    (SimplifiedChinese, SignOutDescription) =>
      "退出后将移除本机 Codex 使用的 ChatGPT 登录凭据。"
    (TraditionalChinese, SignOutDescription) =>
      "登出後將移除本機 Codex 使用的 ChatGPT 登入憑證。"
    (Japanese, SignOutDescription) =>
      "このコンピューターで Codex が使用する ChatGPT の認証情報を削除します。"
    (English, RemoveDevice) => "Remove"
    (Spanish, RemoveDevice) => "Eliminar"
    (SimplifiedChinese, RemoveDevice) => "移除"
    (TraditionalChinese, RemoveDevice) => "移除"
    (Japanese, RemoveDevice) => "削除"
    (English, RemovingDevice) => "Removing…"
    (Spanish, RemovingDevice) => "Eliminando…"
    (SimplifiedChinese, RemovingDevice) => "正在移除…"
    (TraditionalChinese, RemovingDevice) => "正在移除…"
    (Japanese, RemovingDevice) => "削除中…"
    (English, RemoveDeviceWarning) =>
      "This immediately disconnects the device. You can add it back anytime."
    (Spanish, RemoveDeviceWarning) =>
      "Esto desconecta el dispositivo inmediatamente. Puedes volver a añadirlo cuando quieras."
    (SimplifiedChinese, RemoveDeviceWarning) =>
      "移除后将立即断开该设备的远程连接，之后可随时重新添加。"
    (TraditionalChinese, RemoveDeviceWarning) =>
      "移除後將立即中斷該裝置的遠端連線，之後可隨時重新新增。"
    (Japanese, RemoveDeviceWarning) =>
      "デバイスの接続が直ちに切断されます。いつでも再追加できます。"
    (English, Devices) => "Connected devices"
    (Spanish, Devices) => "Dispositivos conectados"
    (SimplifiedChinese, Devices) => "已连接设备"
    (TraditionalChinese, Devices) => "已連線裝置"
    (Japanese, Devices) => "接続済みデバイス"
    (English, DeviceOffline) => "Offline"
    (Spanish, DeviceOffline) => "Sin conexión"
    (SimplifiedChinese, DeviceOffline) => "离线"
    (TraditionalChinese, DeviceOffline) => "離線"
    (Japanese, DeviceOffline) => "オフライン"
    (English, DeviceIncompatible) => "Incompatible version"
    (Spanish, DeviceIncompatible) => "Versión incompatible"
    (SimplifiedChinese, DeviceIncompatible) => "版本不兼容"
    (TraditionalChinese, DeviceIncompatible) => "版本不相容"
    (Japanese, DeviceIncompatible) => "互換性のないバージョン"
    (English, NoDevices) => "No devices"
    (Spanish, NoDevices) => "No hay dispositivos"
    (SimplifiedChinese, NoDevices) => "暂无设备"
    (TraditionalChinese, NoDevices) => "暫無裝置"
    (Japanese, NoDevices) => "デバイスなし"
    (English, LoadingDevices) => "Loading…"
    (Spanish, LoadingDevices) => "Cargando…"
    (SimplifiedChinese, LoadingDevices) => "正在加载…"
    (TraditionalChinese, LoadingDevices) => "正在載入…"
    (Japanese, LoadingDevices) => "読み込み中…"
    (English, SignIn) => "Sign in"
    (Spanish, SignIn) => "Iniciar sesión"
    (SimplifiedChinese, SignIn) => "登录"
    (TraditionalChinese, SignIn) => "登入"
    (Japanese, SignIn) => "ログイン"
    (English, SignInChatGPT) => "Sign in with ChatGPT"
    (Spanish, SignInChatGPT) => "Iniciar sesión con ChatGPT"
    (SimplifiedChinese, SignInChatGPT) => "使用 ChatGPT 登录"
    (TraditionalChinese, SignInChatGPT) => "使用 ChatGPT 登入"
    (Japanese, SignInChatGPT) => "ChatGPT でログイン"
    (English, CodexAccountDescription) =>
      "Codex conversations run with your ChatGPT account."
    (Spanish, CodexAccountDescription) =>
      "Las conversaciones de Codex se ejecutan con tu cuenta de ChatGPT."
    (SimplifiedChinese, CodexAccountDescription) =>
      "Codex 对话使用你的 ChatGPT 账号运行。"
    (TraditionalChinese, CodexAccountDescription) =>
      "Codex 對話使用你的 ChatGPT 帳號執行。"
    (Japanese, CodexAccountDescription) =>
      "Codex チャットはあなたの ChatGPT アカウントで実行されます。"
    (English, SignInPage) => "Sign-in page"
    (Spanish, SignInPage) => "Página de inicio de sesión"
    (SimplifiedChinese, SignInPage) => "登录页面"
    (TraditionalChinese, SignInPage) => "登入頁面"
    (Japanese, SignInPage) => "ログインページ"
    (English, Open) => "Open"
    (Spanish, Open) => "Abrir"
    (SimplifiedChinese, Open) => "打开"
    (TraditionalChinese, Open) => "開啟"
    (Japanese, Open) => "開く"
    (English, CancelSignIn) => "Cancel sign-in"
    (Spanish, CancelSignIn) => "Cancelar inicio de sesión"
    (SimplifiedChinese, CancelSignIn) => "取消登录"
    (TraditionalChinese, CancelSignIn) => "取消登入"
    (Japanese, CancelSignIn) => "ログインをキャンセル"
    (English, FinishSignIn) =>
      "Finish signing in on the browser page, or cancel the attempt."
    (Spanish, FinishSignIn) =>
      "Termina de iniciar sesión en el navegador o cancela el intento."
    (SimplifiedChinese, FinishSignIn) =>
      "请在浏览器页面完成登录，或取消本次登录。"
    (TraditionalChinese, FinishSignIn) =>
      "請在瀏覽器頁面完成登入，或取消本次登入。"
    (Japanese, FinishSignIn) =>
      "ブラウザーでログインを完了するか、今回のログインをキャンセルしてください。"
    (English, Configuration) => "Configuration"
    (Spanish, Configuration) => "Configuración"
    (SimplifiedChinese, Configuration) => "配置"
    (TraditionalChinese, Configuration) => "配置"
    (Japanese, Configuration) => "構成"
    (English, OpenConfig) => "Open config.toml"
    (Spanish, OpenConfig) => "Abrir config.toml"
    (SimplifiedChinese, OpenConfig) => "打开 config.toml"
    (TraditionalChinese, OpenConfig) => "開啟 config.toml"
    (Japanese, OpenConfig) => "config.toml を開く"
    (English, ConfigDescription) =>
      "Opens Codex's config.toml (created if missing). Restart to apply changes."
    (Spanish, ConfigDescription) =>
      "Abre el config.toml de Codex (se crea si no existe). Reinicia para aplicar los cambios."
    (SimplifiedChinese, ConfigDescription) =>
      "打开 Codex 的 config.toml（不存在将自动创建），修改后需重启生效。"
    (TraditionalChinese, ConfigDescription) =>
      "開啟 Codex 的 config.toml（不存在將自動建立），修改後需重啟生效。"
    (Japanese, ConfigDescription) =>
      "Codex の config.toml を開きます（存在しない場合は作成）。変更を反映するには再起動してください。"
    (English, RemoteCodex) => "Remote Codex"
    (Spanish, RemoteCodex) => "Codex remoto"
    (SimplifiedChinese, RemoteCodex) => "远程 Codex"
    (TraditionalChinese, RemoteCodex) => "遠端 Codex"
    (Japanese, RemoteCodex) => "リモート Codex"
    (English, RefreshAccount) => "Refresh account"
    (Spanish, RefreshAccount) => "Actualizar cuenta"
    (SimplifiedChinese, RefreshAccount) => "刷新账号"
    (TraditionalChinese, RefreshAccount) => "重新整理帳號"
    (Japanese, RefreshAccount) => "アカウントを更新"
    (English, RemoteCodexDescription) =>
      "Run codex login --device-auth in this host's terminal. Configure ~/.codex/config.toml on the remote host; credentials remain there."
    (Spanish, RemoteCodexDescription) =>
      "Ejecuta codex login --device-auth en el terminal de este host. Configura ~/.codex/config.toml en el host remoto; las credenciales permanecen allí."
    (SimplifiedChinese, RemoteCodexDescription) =>
      "在此主机的终端中运行 codex login --device-auth。在远程主机上配置 ~/.codex/config.toml；凭据保留在远程主机上。"
    (TraditionalChinese, RemoteCodexDescription) =>
      "在此主機的終端機中執行 codex login --device-auth。在遠端主機上設定 ~/.codex/config.toml；憑證保留在遠端主機上。"
    (Japanese, RemoteCodexDescription) =>
      "このホストのターミナルで codex login --device-auth を実行してください。~/.codex/config.toml はリモートホストで設定し、認証情報もそこに保持されます。"
    (English, LocalApiFallback) => "API key fallback from this computer"
    (Spanish, LocalApiFallback) => "Clave API de respaldo de este equipo"
    (SimplifiedChinese, LocalApiFallback) =>
      "使用此电脑的备用 API 密钥"
    (TraditionalChinese, LocalApiFallback) =>
      "使用此電腦的備用 API 金鑰"
    (Japanese, LocalApiFallback) =>
      "このコンピュータの予備 API キー"
    (English, OpenLocalApiSettings) => "Open local API settings"
    (Spanish, OpenLocalApiSettings) => "Abrir configuración de API local"
    (SimplifiedChinese, OpenLocalApiSettings) => "打开本机 API 设置"
    (TraditionalChinese, OpenLocalApiSettings) => "開啟本機 API 設定"
    (Japanese, OpenLocalApiSettings) => "ローカル API 設定を開く"
    (English, LocalApiFallbackDescription) =>
      "Remote API settings take priority; this computer supplies only a fallback key. Reconnect after editing."
    (Spanish, LocalApiFallbackDescription) =>
      "Prioridad a la configuración remota; este equipo solo aporta una clave de respaldo. Reconecta tras cambiarla."
    (SimplifiedChinese, LocalApiFallbackDescription) =>
      "优先使用远程设置，本机仅提供备用密钥。修改后请重连。"
    (TraditionalChinese, LocalApiFallbackDescription) =>
      "優先使用遠端設定，本機僅提供備用金鑰。修改後請重連。"
    (Japanese, LocalApiFallbackDescription) =>
      "リモート設定を優先し、この PC は予備キーのみ提供します。変更後は再接続してください。"
    (English, LocalConsole) => "Local console"
    (Spanish, LocalConsole) => "Consola local"
    (SimplifiedChinese, LocalConsole) => "本机控制台"
    (TraditionalChinese, LocalConsole) => "本機主控台"
    (Japanese, LocalConsole) => "ローカルコンソール"
    (English, LocalConsoleDescription) =>
      "Development build · Open this host's local web console in your browser."
    (Spanish, LocalConsoleDescription) =>
      "Versión de desarrollo · Abre la consola web local de este host en tu navegador."
    (SimplifiedChinese, LocalConsoleDescription) =>
      "开发模式 · 在浏览器中打开本机 Web 控制台。"
    (TraditionalChinese, LocalConsoleDescription) =>
      "開發模式 · 在瀏覽器中開啟本機 Web 主控台。"
    (Japanese, LocalConsoleDescription) =>
      "開発ビルド · このホストのローカル Web コンソールをブラウザーで開きます。"
    (English, RemoteControl) => "Remote control"
    (Spanish, RemoteControl) => "Control remoto"
    (SimplifiedChinese, RemoteControl) => "远程控制"
    (TraditionalChinese, RemoteControl) => "遠端控制"
    (Japanese, RemoteControl) => "リモート操作"
    (English, CheckingSignIn) => "Checking sign-in…"
    (Spanish, CheckingSignIn) => "Comprobando inicio de sesión…"
    (SimplifiedChinese, CheckingSignIn) => "正在检查登录状态…"
    (TraditionalChinese, CheckingSignIn) => "正在檢查登入狀態…"
    (Japanese, CheckingSignIn) => "ログイン状態を確認中…"
    (English, EnvironmentRelay) =>
      "Managed by the environment (OPENSEEK_RELAY_URL). Signing out does not close this debug connection."
    (Spanish, EnvironmentRelay) =>
      "Gestionado por el entorno (OPENSEEK_RELAY_URL). Cerrar sesión no cierra esta conexión de depuración."
    (SimplifiedChinese, EnvironmentRelay) =>
      "由环境变量 OPENSEEK_RELAY_URL 管理。退出账号不会关闭此调试连接。"
    (TraditionalChinese, EnvironmentRelay) =>
      "由環境變數 OPENSEEK_RELAY_URL 管理。登出帳號不會關閉此偵錯連線。"
    (Japanese, EnvironmentRelay) =>
      "環境変数 OPENSEEK_RELAY_URL で管理されています。ログアウトしてもこのデバッグ接続は閉じません。"
    (English, OnlineRelay) => "Online · Reachable from your browser"
    (Spanish, OnlineRelay) => "En línea · Accesible desde tu navegador"
    (SimplifiedChinese, OnlineRelay) =>
      "在线 · 可通过浏览器远程访问"
    (TraditionalChinese, OnlineRelay) =>
      "線上 · 可透過瀏覽器遠端存取"
    (Japanese, OnlineRelay) =>
      "オンライン · ブラウザーからアクセス可能"
    (English, ConnectingRelay) => "Connecting to relay…"
    (Spanish, ConnectingRelay) => "Conectando al servicio de retransmisión…"
    (SimplifiedChinese, ConnectingRelay) => "正在连接中继服务…"
    (TraditionalChinese, ConnectingRelay) => "正在連線中繼服務…"
    (Japanese, ConnectingRelay) => "リレーサービスに接続中…"
    (English, SignedInAs) => "Signed in as"
    (Spanish, SignedInAs) => "Sesión iniciada como"
    (SimplifiedChinese, SignedInAs) => "已登录账号"
    (TraditionalChinese, SignedInAs) => "已登入帳號"
    (Japanese, SignedInAs) => "ログイン中のアカウント"
    (English, Disconnect) => "Disconnect"
    (Spanish, Disconnect) => "Desconectar"
    (SimplifiedChinese, Disconnect) => "断开连接"
    (TraditionalChinese, Disconnect) => "斷開連線"
    (Japanese, Disconnect) => "切断"
    (English, ThisMachine) => "This computer"
    (Spanish, ThisMachine) => "Este equipo"
    (SimplifiedChinese, ThisMachine) => "此电脑"
    (TraditionalChinese, ThisMachine) => "此電腦"
    (Japanese, ThisMachine) => "このコンピューター"
    (English, DevicePage) => "Device page"
    (Spanish, DevicePage) => "Página del dispositivo"
    (SimplifiedChinese, DevicePage) => "设备页面"
    (TraditionalChinese, DevicePage) => "裝置頁面"
    (Japanese, DevicePage) => "デバイスページ"
    (English, RegisterRelay) =>
      "Registers this computer so your browser can drive it through the relay."
    (Spanish, RegisterRelay) =>
      "Registra este equipo para controlarlo desde el navegador a través del relay."
    (SimplifiedChinese, RegisterRelay) =>
      "注册此电脑，以便通过中继服务在浏览器中远程控制。"
    (TraditionalChinese, RegisterRelay) =>
      "註冊此電腦，以便透過中繼服務在瀏覽器中遠端控制。"
    (Japanese, RegisterRelay) =>
      "このデバイスを登録し、リレーサービス経由でブラウザーからリモート操作します。"
    (English, WaitingBrowser) => "Finish signing in in your browser…"
    (Spanish, WaitingBrowser) =>
      "Completa el inicio de sesión en tu navegador…"
    (SimplifiedChinese, WaitingBrowser) => "请在浏览器中完成登录…"
    (TraditionalChinese, WaitingBrowser) => "請在瀏覽器中完成登入…"
    (Japanese, WaitingBrowser) =>
      "ブラウザーでログインを完了してください…"
    (English, ConnectGitHub) => "Connect with GitHub"
    (Spanish, ConnectGitHub) => "Conectar con GitHub"
    (SimplifiedChinese, ConnectGitHub) => "使用 GitHub 连接"
    (TraditionalChinese, ConnectGitHub) => "使用 GitHub 連線"
    (Japanese, ConnectGitHub) => "GitHub で接続"
    (English, Cancel) => "Cancel"
    (Spanish, Cancel) => "Cancelar"
    (SimplifiedChinese, Cancel) => "取消"
    (TraditionalChinese, Cancel) => "取消"
    (Japanese, Cancel) => "キャンセル"
    (English, Problem) => "Problem"
    (Spanish, Problem) => "Problema"
    (SimplifiedChinese, Problem) => "问题"
    (TraditionalChinese, Problem) => "問題"
    (Japanese, Problem) => "問題"
    (English, CheckingUpdate) => "Checking…"
    (Spanish, CheckingUpdate) => "Comprobando…"
    (SimplifiedChinese, CheckingUpdate) => "正在检查…"
    (TraditionalChinese, CheckingUpdate) => "正在檢查…"
    (Japanese, CheckingUpdate) => "確認中…"
    (English, UpToDate) => "You are up to date."
    (Spanish, UpToDate) => "La aplicación está actualizada."
    (SimplifiedChinese, UpToDate) => "已是最新版本。"
    (TraditionalChinese, UpToDate) => "已是最新版本。"
    (Japanese, UpToDate) => "最新バージョンです。"
    (English, DeepseekHint) =>
      "Requests go straight to api.deepseek.com with your key."
    (Spanish, DeepseekHint) =>
      "Las solicitudes se envían directamente a api.deepseek.com con tu clave."
    (SimplifiedChinese, DeepseekHint) =>
      "请求使用你的密钥直接发送至 api.deepseek.com。"
    (TraditionalChinese, DeepseekHint) =>
      "請求使用你的金鑰直接傳送至 api.deepseek.com。"
    (Japanese, DeepseekHint) =>
      "リクエストはあなたのキーを使用して api.deepseek.com に直接送信されます。"
    (English, MoonBit365Hint) =>
      "Routes DeepSeek through your MoonBit 365 account (allowlist required). Requests are used to improve MoonBit 365; use a BYOK provider to opt out."
    (Spanish, MoonBit365Hint) =>
      "Envía las solicitudes de DeepSeek a través de tu cuenta de MoonBit 365 (requiere autorización). Se usan para mejorar MoonBit 365; usa un proveedor con tu propia clave para excluirlas."
    (SimplifiedChinese, MoonBit365Hint) =>
      "通过 MoonBit 365 账号代理调用 DeepSeek（需开通权限）。请求数据将用于改进产品，如需隐私隔离请切换为自带密钥的服务商。"
    (TraditionalChinese, MoonBit365Hint) =>
      "透過 MoonBit 365 帳號代理呼叫 DeepSeek（需開通權限）。請求資料將用於改進產品，如需隱私隔離請切換為自帶金鑰的服務商。"
    (Japanese, MoonBit365Hint) =>
      "MoonBit 365 アカウント経由で DeepSeek を利用します（許可リストへの登録が必要）。リクエストは MoonBit 365 の改善に使用されます。対象外にするには、自分の API キーを使うプロバイダーに切り替えてください。"
    (English, GlmHint) => "Requests go straight to api.z.ai with your key."
    (Spanish, GlmHint) =>
      "Las solicitudes se envían directamente a api.z.ai con tu clave."
    (SimplifiedChinese, GlmHint) =>
      "请求使用你的密钥直接发送至 api.z.ai。"
    (TraditionalChinese, GlmHint) =>
      "請求使用你的金鑰直接傳送至 api.z.ai。"
    (Japanese, GlmHint) =>
      "リクエストはあなたのキーを使用して api.z.ai に直接送信されます。"
    (English, OpenRouterHint) =>
      "DeepSeek requests go through OpenRouter with your key."
    (Spanish, OpenRouterHint) =>
      "Las solicitudes de DeepSeek se envían a través de OpenRouter con tu clave."
    (SimplifiedChinese, OpenRouterHint) =>
      "DeepSeek 请求使用你的密钥通过 OpenRouter 发送。"
    (TraditionalChinese, OpenRouterHint) =>
      "DeepSeek 請求使用你的金鑰透過 OpenRouter 傳送。"
    (Japanese, OpenRouterHint) =>
      "DeepSeek へのリクエストは、あなたのキーで OpenRouter 経由で送信されます。"
    (English, CustomHint) =>
      "Any OpenAI-compatible chat-completions URL; key optional."
    (Spanish, CustomHint) =>
      "Cualquier URL de chat-completions compatible con OpenAI; clave opcional."
    (SimplifiedChinese, CustomHint) =>
      "支持任意兼容 OpenAI 的 chat-completions URL；密钥可选。"
    (TraditionalChinese, CustomHint) =>
      "支援任意相容 OpenAI 的 chat-completions URL；金鑰可選。"
    (Japanese, CustomHint) =>
      "OpenAI 互換の chat-completions URL に対応しています。キーは任意です。"
    (English, DeepseekStepOne) => "Open platform.deepseek.com and sign in."
    (Spanish, DeepseekStepOne) => "Abre platform.deepseek.com e inicia sesión."
    (SimplifiedChinese, DeepseekStepOne) =>
      "打开 platform.deepseek.com 并登录。"
    (TraditionalChinese, DeepseekStepOne) =>
      "開啟 platform.deepseek.com 並登入。"
    (Japanese, DeepseekStepOne) =>
      "platform.deepseek.com を開いてログインしてください。"
    (English, MoonBit365StepOne) =>
      "Sign in to MoonBit 365 below or in Settings → General."
    (Spanish, MoonBit365StepOne) =>
      "Inicia sesión en MoonBit 365 a continuación o en Configuración → General."
    (SimplifiedChinese, MoonBit365StepOne) =>
      "在下方或「设置 → 通用」中登录 MoonBit 365 账号。"
    (TraditionalChinese, MoonBit365StepOne) =>
      "在下方或「設定 → 一般」中登入 MoonBit 365 帳號。"
    (Japanese, MoonBit365StepOne) =>
      "下または「設定 → 一般」から MoonBit 365 にログインしてください。"
    (English, MoonBit365StepTwo) =>
      "Ask an administrator to enable DeepSeek proxy access for your account."
    (Spanish, MoonBit365StepTwo) =>
      "Pide a un administrador que habilite el acceso al proxy de DeepSeek para tu cuenta."
    (SimplifiedChinese, MoonBit365StepTwo) =>
      "请联系管理员为你的账号开启 DeepSeek 代理访问权限。"
    (TraditionalChinese, MoonBit365StepTwo) =>
      "請聯絡管理員為你的帳號開啟 DeepSeek 代理存取權限。"
    (Japanese, MoonBit365StepTwo) =>
      "管理者にアカウントの DeepSeek プロキシ利用許可を有効にしてもらってください。"
    (English, CreateKey) => "Create an API key under API Keys."
    (Spanish, CreateKey) => "Crea una clave de API en API Keys."
    (SimplifiedChinese, CreateKey) => "在 API Keys 页面创建 API 密钥。"
    (TraditionalChinese, CreateKey) => "在 API Keys 頁面建立 API 金鑰。"
    (Japanese, CreateKey) =>
      "API Keys ページで API キーを作成してください。"
    (English, DeepseekPasteKey) =>
      "Paste it into the DeepSeek API key field below and save."
    (Spanish, DeepseekPasteKey) =>
      "Pégala en el campo de clave de API de DeepSeek y guarda."
    (SimplifiedChinese, DeepseekPasteKey) =>
      "将密钥粘贴至下方 DeepSeek API 密钥输入框并保存。"
    (TraditionalChinese, DeepseekPasteKey) =>
      "將金鑰貼上至下方 DeepSeek API 金鑰輸入框並儲存。"
    (Japanese, DeepseekPasteKey) =>
      "下の DeepSeek API キー欄に貼り付けて保存してください。"
    (English, GlmStepOne) => "Open z.ai and sign in."
    (Spanish, GlmStepOne) => "Abre z.ai e inicia sesión."
    (SimplifiedChinese, GlmStepOne) => "打开 z.ai 并登录。"
    (TraditionalChinese, GlmStepOne) => "開啟 z.ai 並登入。"
    (Japanese, GlmStepOne) =>
      "z.ai を開いてログインしてください。"
    (English, GlmPasteKey) =>
      "Paste it into the GLM API key field below and save."
    (Spanish, GlmPasteKey) =>
      "Pégala en el campo de clave de API de GLM y guarda."
    (SimplifiedChinese, GlmPasteKey) =>
      "将密钥粘贴至下方 GLM API 密钥输入框并保存。"
    (TraditionalChinese, GlmPasteKey) =>
      "將金鑰貼上至下方 GLM API 金鑰輸入框並儲存。"
    (Japanese, GlmPasteKey) =>
      "下の GLM API キー欄に貼り付けて保存してください。"
    (English, OpenRouterStepOne) => "Open openrouter.ai and create an API key."
    (Spanish, OpenRouterStepOne) =>
      "Abre openrouter.ai y crea una clave de API."
    (SimplifiedChinese, OpenRouterStepOne) =>
      "打开 openrouter.ai 并创建 API 密钥。"
    (TraditionalChinese, OpenRouterStepOne) =>
      "開啟 openrouter.ai 並建立 API 金鑰。"
    (Japanese, OpenRouterStepOne) =>
      "openrouter.ai を開いて API キーを作成してください。"
    (English, OpenRouterPasteKey) => "Paste the OpenRouter API key and save."
    (Spanish, OpenRouterPasteKey) =>
      "Pega la clave de API de OpenRouter y guarda."
    (SimplifiedChinese, OpenRouterPasteKey) =>
      "粘贴 OpenRouter API 密钥并保存。"
    (TraditionalChinese, OpenRouterPasteKey) =>
      "貼上 OpenRouter API 金鑰並儲存。"
    (Japanese, OpenRouterPasteKey) =>
      "OpenRouter API キーを貼り付けて保存してください。"
    (English, StartEndpoint) =>
      "Start an OpenAI-compatible endpoint (Ollama, LM Studio, a proxy…)."
    (Spanish, StartEndpoint) =>
      "Inicia un endpoint compatible con OpenAI (Ollama, LM Studio, un proxy…)."
    (SimplifiedChinese, StartEndpoint) =>
      "启动兼容 OpenAI 的服务端点（Ollama、LM Studio、代理服务等）。"
    (TraditionalChinese, StartEndpoint) =>
      "啟動相容 OpenAI 的服務端點（Ollama、LM Studio、代理服務等）。"
    (Japanese, StartEndpoint) =>
      "OpenAI 互換のエンドポイント（Ollama、LM Studio、プロキシなど）を起動してください。"
    (English, EnterEndpoint) => "Enter its chat-completions URL below."
    (Spanish, EnterEndpoint) =>
      "Introduce su URL de chat-completions a continuación."
    (SimplifiedChinese, EnterEndpoint) =>
      "在下方输入其 chat-completions URL。"
    (TraditionalChinese, EnterEndpoint) =>
      "在下方輸入其 chat-completions URL。"
    (Japanese, EnterEndpoint) =>
      "その chat-completions URL を下に入力してください。"
    (English, OptionalEndpointKey) =>
      "Add the endpoint's key if it requires one."
    (Spanish, OptionalEndpointKey) =>
      "Añade la clave del endpoint si la requiere."
    (SimplifiedChinese, OptionalEndpointKey) =>
      "如果端点需要密钥，请填写密钥。"
    (TraditionalChinese, OptionalEndpointKey) =>
      "如果端點需要金鑰，請填寫金鑰。"
    (Japanese, OptionalEndpointKey) =>
      "エンドポイントにキーが必要な場合は入力してください。"
    (English, OwnProviderDescription) =>
      "Requests go directly to your provider (billed to you). Key stays local; MoonBit 365 never reads it."
    (Spanish, OwnProviderDescription) =>
      "Las solicitudes van directo a tu proveedor (a tu cargo). La clave es local; MoonBit 365 nunca la lee."
    (SimplifiedChinese, OwnProviderDescription) =>
      "请求直接发往你的服务商（由你的账号计费），密钥仅存本地，MoonBit 365 不会读取。"
    (TraditionalChinese, OwnProviderDescription) =>
      "請求直接傳送至你的服務商（由你的帳號計費），金鑰僅存本機，MoonBit 365 不會讀取。"
    (Japanese, OwnProviderDescription) =>
      "リクエストはプロバイダーへ直接送信されます（ご自身のアカウントに課金）。キーはローカル保存のみで MoonBit 365 は読み取りません。"
    (English, DeepseekKeysLink) => "platform.deepseek.com → API Keys"
    (Spanish, DeepseekKeysLink) => "platform.deepseek.com → API Keys"
    (SimplifiedChinese, DeepseekKeysLink) =>
      "platform.deepseek.com → API 密钥"
    (TraditionalChinese, DeepseekKeysLink) =>
      "platform.deepseek.com → API 金鑰"
    (Japanese, DeepseekKeysLink) => "platform.deepseek.com → API キー"
    (English, GlmKeysLink) => "z.ai → API Keys"
    (Spanish, GlmKeysLink) => "z.ai → API Keys"
    (SimplifiedChinese, GlmKeysLink) => "z.ai → API 密钥"
    (TraditionalChinese, GlmKeysLink) => "z.ai → API 金鑰"
    (Japanese, GlmKeysLink) => "z.ai → API キー"
    (English, ApiEndpoint) => "Provider"
    (Spanish, ApiEndpoint) => "Proveedor"
    (SimplifiedChinese, ApiEndpoint) => "模型服务商"
    (TraditionalChinese, ApiEndpoint) => "模型服務商"
    (Japanese, ApiEndpoint) => "プロバイダー"
    (English, DeepseekOfficial) => "DeepSeek official (your API key)"
    (Spanish, DeepseekOfficial) => "DeepSeek oficial (tu clave de API)"
    (SimplifiedChinese, DeepseekOfficial) => "DeepSeek 官方"
    (TraditionalChinese, DeepseekOfficial) => "DeepSeek 官方"
    (Japanese, DeepseekOfficial) => "DeepSeek 公式"
    (English, MoonBit365AccountSignIn) =>
      "Sign in to your MoonBit 365 account to use the DeepSeek proxy."
    (Spanish, MoonBit365AccountSignIn) =>
      "Inicia sesión en tu cuenta de MoonBit 365 para usar el proxy de DeepSeek."
    (SimplifiedChinese, MoonBit365AccountSignIn) =>
      "请先登录 MoonBit 365 账号以使用 DeepSeek 代理。"
    (TraditionalChinese, MoonBit365AccountSignIn) =>
      "請先登入 MoonBit 365 帳號以使用 DeepSeek 代理。"
    (Japanese, MoonBit365AccountSignIn) =>
      "DeepSeek プロキシを使用するには MoonBit 365 アカウントにログインしてください。"
    (English, MoonBit365AccountSignedIn) =>
      "Signed in · Requests authenticate with your current account."
    (Spanish, MoonBit365AccountSignedIn) =>
      "Sesión iniciada · Las solicitudes se autentican con tu cuenta actual."
    (SimplifiedChinese, MoonBit365AccountSignedIn) =>
      "已登录 · 将使用当前账号凭据发起请求。"
    (TraditionalChinese, MoonBit365AccountSignedIn) =>
      "已登入 · 將使用目前帳號憑證發起請求。"
    (Japanese, MoonBit365AccountSignedIn) =>
      "ログイン済み · リクエストは現在のアカウントで認証されます。"
    (English, MoonBit365AccountDescription) =>
      "No API key is stored on this computer. Access and CNY spending limits are managed by your MoonBit 365 administrator."
    (Spanish, MoonBit365AccountDescription) =>
      "No se guarda ninguna clave de API en este dispositivo. El acceso y los límites de gasto en CNY los gestiona tu administrador de MoonBit 365."
    (SimplifiedChinese, MoonBit365AccountDescription) =>
      "本机无需保存 API 密钥。访问权限与人民币额度上限由 MoonBit 365 管理员配置。"
    (TraditionalChinese, MoonBit365AccountDescription) =>
      "本機無需儲存 API 金鑰。存取權限與人民幣額度上限由 MoonBit 365 管理員設定。"
    (Japanese, MoonBit365AccountDescription) =>
      "このデバイスに API キーは保存されません。利用許可と CNY 上限は MoonBit 365 管理者が管理します。"
    (English, GlmOfficial) => "Z.AI GLM (your API key)"
    (Spanish, GlmOfficial) => "Z.AI GLM (tu clave de API)"
    (SimplifiedChinese, GlmOfficial) => "Z.AI GLM"
    (TraditionalChinese, GlmOfficial) => "Z.AI GLM"
    (Japanese, GlmOfficial) => "Z.AI GLM"
    (English, CustomUrl) => "Custom URL"
    (Spanish, CustomUrl) => "URL personalizada"
    (SimplifiedChinese, CustomUrl) => "自定义 URL"
    (TraditionalChinese, CustomUrl) => "自訂 URL"
    (Japanese, CustomUrl) => "カスタム URL"
    (English, EndpointUrlDescription) =>
      "Base URL (https://host/v1) or full Chat Completions URL. Press Enter to save."
    (SimplifiedChinese, EndpointUrlDescription) =>
      "支持基础地址（https://host/v1）或完整 Chat Completions 地址，按 Enter 保存。"
    (TraditionalChinese, EndpointUrlDescription) =>
      "支援基礎網址（https://host/v1）或完整 Chat Completions 網址，按 Enter 儲存。"
    (Japanese, EndpointUrlDescription) =>
      "ベース URL（https://host/v1）または完全な Chat Completions URL。Enter キーで保存します。"
    (Spanish, EndpointUrlDescription) =>
      "URL base (https://host/v1) o URL completa de Chat Completions. Pulsa Enter para guardar."
    (English, EndpointUrl) => "Endpoint URL"
    (Spanish, EndpointUrl) => "URL del endpoint"
    (SimplifiedChinese, EndpointUrl) => "端点 URL"
    (TraditionalChinese, EndpointUrl) => "端點 URL"
    (Japanese, EndpointUrl) => "エンドポイント URL"
    (English, DeepseekApiKey) => "DeepSeek API key"
    (Spanish, DeepseekApiKey) => "Clave de API de DeepSeek"
    (SimplifiedChinese, DeepseekApiKey) => "DeepSeek API 密钥"
    (TraditionalChinese, DeepseekApiKey) => "DeepSeek API 金鑰"
    (Japanese, DeepseekApiKey) => "DeepSeek API キー"
    (English, GlmApiKey) => "GLM API key"
    (Spanish, GlmApiKey) => "Clave de API de GLM"
    (SimplifiedChinese, GlmApiKey) => "GLM API 密钥"
    (TraditionalChinese, GlmApiKey) => "GLM API 金鑰"
    (Japanese, GlmApiKey) => "GLM API キー"
    (English, OpenRouterApiKey) => "OpenRouter API key"
    (Spanish, OpenRouterApiKey) => "Clave de API de OpenRouter"
    (SimplifiedChinese, OpenRouterApiKey) => "OpenRouter API 密钥"
    (TraditionalChinese, OpenRouterApiKey) => "OpenRouter API 金鑰"
    (Japanese, OpenRouterApiKey) => "OpenRouter API キー"
    (English, CustomApiKey) => "Custom API key"
    (Spanish, CustomApiKey) => "Clave de API personalizada"
    (SimplifiedChinese, CustomApiKey) => "自定义 API 密钥"
    (TraditionalChinese, CustomApiKey) => "自訂 API 金鑰"
    (Japanese, CustomApiKey) => "カスタム API キー"
    (English, SavedKey) => "Saved · Enter to replace"
    (Spanish, SavedKey) => "Guardada · Introduce otra para reemplazarla"
    (SimplifiedChinese, SavedKey) => "已保存，输入新密钥可替换"
    (TraditionalChinese, SavedKey) => "已儲存，輸入新金鑰可替換"
    (Japanese, SavedKey) =>
      "保存済み · 新しいキーを入力すると置き換えます"
    (English, ApiKey) => "API key"
    (Spanish, ApiKey) => "Clave de API"
    (SimplifiedChinese, ApiKey) => "API 密钥"
    (TraditionalChinese, ApiKey) => "API 金鑰"
    (Japanese, ApiKey) => "API キー"
    (English, TestConnection) => "Test connection"
    (Spanish, TestConnection) => "Probar conexión"
    (SimplifiedChinese, TestConnection) => "测试连接"
    (TraditionalChinese, TestConnection) => "測試連線"
    (Japanese, TestConnection) => "接続をテスト"
    (English, TestingConnection) => "Testing connection…"
    (Spanish, TestingConnection) => "Probando conexión…"
    (SimplifiedChinese, TestingConnection) => "正在测试连接…"
    (TraditionalChinese, TestingConnection) => "正在測試連線…"
    (Japanese, TestingConnection) => "接続をテストしています…"
    (English, ConnectionSuccessful) => "Connection successful"
    (Spanish, ConnectionSuccessful) => "Conexión establecida"
    (SimplifiedChinese, ConnectionSuccessful) => "连接成功"
    (TraditionalChinese, ConnectionSuccessful) => "連線成功"
    (Japanese, ConnectionSuccessful) => "接続に成功しました"
    (English, SaveApiKey) => "Save API key"
    (Spanish, SaveApiKey) => "Guardar clave de API"
    (SimplifiedChinese, SaveApiKey) => "保存 API 密钥"
    (TraditionalChinese, SaveApiKey) => "儲存 API 金鑰"
    (Japanese, SaveApiKey) => "API キーを保存"
    (English, KeyStorageDescription) =>
      "Stored locally on this computer and sent only to your provider."
    (Spanish, KeyStorageDescription) =>
      "Se guarda localmente en este equipo y solo se envía a tu proveedor."
    (SimplifiedChinese, KeyStorageDescription) =>
      "仅保存在本地，只会直接发往你选择的服务商。"
    (TraditionalChinese, KeyStorageDescription) =>
      "僅儲存在本機，只會直接傳送至你選擇的服務商。"
    (Japanese, KeyStorageDescription) =>
      "このコンピューターにローカル保存され、選択したプロバイダーにのみ送信されます。"
    (English, Language) => "Language"
    (Spanish, Language) => "Idioma"
    (SimplifiedChinese, Language) => "语言"
    (TraditionalChinese, Language) => "語言"
    (Japanese, Language) => "言語"
    (English, LanguageDescription) => "Display language for the app interface."
    (Spanish, LanguageDescription) =>
      "Idioma de visualización de la interfaz de la aplicación."
    (SimplifiedChinese, LanguageDescription) => "应用界面的显示语言。"
    (TraditionalChinese, LanguageDescription) =>
      "應用程式介面的顯示語言。"
    (Japanese, LanguageDescription) =>
      "アプリのインターフェースの表示言語。"
    (English, System) => "System"
    (Spanish, System) => "Sistema"
    (SimplifiedChinese, System) => "跟随系统"
    (TraditionalChinese, System) => "跟隨系統"
    (Japanese, System) => "システムに従う"
    (English, Settings) => "Settings"
    (Spanish, Settings) => "Configuración"
    (SimplifiedChinese, Settings) => "设置"
    (TraditionalChinese, Settings) => "設定"
    (Japanese, Settings) => "設定"
    (English, Preferences) => "Preferences"
    (Spanish, Preferences) => "Preferencias"
    (SimplifiedChinese, Preferences) => "偏好设置"
    (TraditionalChinese, Preferences) => "偏好設定"
    (Japanese, Preferences) => "環境設定"
    (English, TranscriptView) => "Conversation view"
    (Spanish, TranscriptView) => "Vista de conversación"
    (SimplifiedChinese, TranscriptView) => "对话显示"
    (TraditionalChinese, TranscriptView) => "對話顯示"
    (Japanese, TranscriptView) => "会話の表示"
    (English, TranscriptViewDescription) =>
      "Control how much tool and step detail appears in chat. Narrow screens always use Minimal."
    (Spanish, TranscriptViewDescription) =>
      "Controla cuánto detalle de herramientas y pasos aparece en la conversación. Las pantallas estrechas siempre usan la vista mínima."
    (SimplifiedChinese, TranscriptViewDescription) =>
      "控制对话中展示的工具调用与步骤细节（窄屏自动使用精简模式）。"
    (TraditionalChinese, TranscriptViewDescription) =>
      "控制對話中顯示的工具呼叫與步驟細節（窄螢幕自動使用精簡模式）。"
    (Japanese, TranscriptViewDescription) =>
      "会話に表示するツールやステップの詳細度を設定します。狭い画面では常に簡易表示になります。"
    (English, SidebarLayout) => "Sidebar layout"
    (Spanish, SidebarLayout) => "Diseño de la barra lateral"
    (SimplifiedChinese, SidebarLayout) => "侧边栏布局"
    (TraditionalChinese, SidebarLayout) => "側邊欄版面"
    (Japanese, SidebarLayout) => "サイドバーのレイアウト"
    (English, SidebarLayoutDescription) =>
      "Show all projects together, or focus on the active one."
    (Spanish, SidebarLayoutDescription) =>
      "Muestra todos los proyectos juntos o céntrate en el proyecto activo."
    (SimplifiedChinese, SidebarLayoutDescription) =>
      "并列浏览所有项目，或仅聚焦当前项目。"
    (TraditionalChinese, SidebarLayoutDescription) =>
      "並列瀏覽所有專案，或僅聚焦目前專案。"
    (Japanese, SidebarLayoutDescription) =>
      "すべてのプロジェクトをまとめて表示するか、アクティブなプロジェクトだけに集中します。"
    (English, ProjectOverview) => "Overview"
    (Spanish, ProjectOverview) => "Vista general"
    (SimplifiedChinese, ProjectOverview) => "总览"
    (TraditionalChinese, ProjectOverview) => "總覽"
    (Japanese, ProjectOverview) => "一覧"
    (English, ProjectFocus) => "Focus"
    (Spanish, ProjectFocus) => "Enfoque"
    (SimplifiedChinese, ProjectFocus) => "聚焦"
    (TraditionalChinese, ProjectFocus) => "聚焦"
    (Japanese, ProjectFocus) => "集中"
    (English, RecentConversations) => "Recent conversations"
    (Spanish, RecentConversations) => "Conversaciones recientes"
    (SimplifiedChinese, RecentConversations) => "最近对话"
    (TraditionalChinese, RecentConversations) => "最近對話"
    (Japanese, RecentConversations) => "最近の会話"
    (English, MinimalView) => "Minimal"
    (Spanish, MinimalView) => "Mínima"
    (SimplifiedChinese, MinimalView) => "精简"
    (TraditionalChinese, MinimalView) => "精簡"
    (Japanese, MinimalView) => "簡易"
    (English, DetailView) => "Detail"
    (Spanish, DetailView) => "Detallada"
    (SimplifiedChinese, DetailView) => "详细"
    (TraditionalChinese, DetailView) => "詳細"
    (Japanese, DetailView) => "詳細"
    (English, Interface) => "Interface"
    (Spanish, Interface) => "Interfaz"
    (SimplifiedChinese, Interface) => "界面"
    (TraditionalChinese, Interface) => "介面"
    (Japanese, Interface) => "インターフェース"
    (English, Engine) => "Engine"
    (Spanish, Engine) => "Motor"
    (SimplifiedChinese, Engine) => "引擎"
    (TraditionalChinese, Engine) => "引擎"
    (Japanese, Engine) => "エンジン"
    (English, MaxSteps) => "Max steps"
    (Spanish, MaxSteps) => "Máximo de pasos"
    (SimplifiedChinese, MaxSteps) => "最大步数"
    (TraditionalChinese, MaxSteps) => "最大步數"
    (Japanese, MaxSteps) => "最大ステップ数"
    (English, MaxStepsDescription) =>
      "Maximum tool and reasoning steps per turn."
    (Spanish, MaxStepsDescription) =>
      "Máximo de pasos de herramientas y razonamiento por turno."
    (SimplifiedChinese, MaxStepsDescription) =>
      "单轮任务允许执行的最大步骤数上限。"
    (TraditionalChinese, MaxStepsDescription) =>
      "單輪任務允許執行的最大步驟數上限。"
    (Japanese, MaxStepsDescription) =>
      "1 ターンで実行できるツールと推論の最大ステップ数。"
    (English, Followup) => "Follow-up messages"
    (Spanish, Followup) => "Mensajes de seguimiento"
    (SimplifiedChinese, Followup) => "后续消息"
    (TraditionalChinese, Followup) => "後續訊息"
    (Japanese, Followup) => "追加メッセージ"
    (English, Steer) => "Steer"
    (Spanish, Steer) => "Orientar"
    (SimplifiedChinese, Steer) => "立即引导"
    (TraditionalChinese, Steer) => "立即引導"
    (Japanese, Steer) => "今すぐ指示"
    (English, Queue) => "Queue"
    (Spanish, Queue) => "Cola"
    (SimplifiedChinese, Queue) => "加入队列"
    (TraditionalChinese, Queue) => "加入佇列"
    (Japanese, Queue) => "キューに追加"
    (English, FollowupDescription) =>
      "When sending a message mid-task, steer the current run or queue it for next. Can be overridden beside Send."
    (Spanish, FollowupDescription) =>
      "Al enviar un mensaje durante una tarea, orienta la ejecución actual o ponlo en cola para la siguiente. Puedes cambiarlo junto a Enviar."
    (SimplifiedChinese, FollowupDescription) =>
      "任务运行时发送新消息，默认立即引导当前任务或排队等待（发送时可临时切换）。"
    (TraditionalChinese, FollowupDescription) =>
      "任務執行時傳送新訊息，預設立即引導目前任務或排隊等候（傳送時可暫時切換）。"
    (Japanese, FollowupDescription) =>
      "タスク実行中にメッセージを送る際、現在の実行に指示するか、次の実行のためにキューに追加します。送信ボタンの隣で一時的に変更できます。"
    (English, Theme) => "Theme"
    (Spanish, Theme) => "Tema"
    (SimplifiedChinese, Theme) => "主题"
    (TraditionalChinese, Theme) => "主題"
    (Japanese, Theme) => "テーマ"
    (English, Light) => "Light"
    (Spanish, Light) => "Claro"
    (SimplifiedChinese, Light) => "浅色"
    (TraditionalChinese, Light) => "淺色"
    (Japanese, Light) => "ライト"
    (English, Dark) => "Dark"
    (Spanish, Dark) => "Oscuro"
    (SimplifiedChinese, Dark) => "深色"
    (TraditionalChinese, Dark) => "深色"
    (Japanese, Dark) => "ダーク"
    (English, ThemeDescription) =>
      "Applies to the interface, editor, and terminal."
    (Spanish, ThemeDescription) =>
      "Se aplica a la interfaz, el editor y la terminal."
    (SimplifiedChinese, ThemeDescription) =>
      "同时应用于界面、编辑器与终端。"
    (TraditionalChinese, ThemeDescription) =>
      "同時套用於介面、編輯器與終端機。"
    (Japanese, ThemeDescription) =>
      "インターフェース、エディター、ターミナルに適用します。"
    (English, FontSize) => "Font size"
    (Spanish, FontSize) => "Tamaño de fuente"
    (SimplifiedChinese, FontSize) => "字号"
    (TraditionalChinese, FontSize) => "字型大小"
    (Japanese, FontSize) => "フォントサイズ"
    (English, FontSizeDescription) =>
      "Adjusts interface text size; code scales proportionally."
    (Spanish, FontSizeDescription) =>
      "Ajusta el tamaño del texto de la interfaz; el código se escala proporcionalmente."
    (SimplifiedChinese, FontSizeDescription) =>
      "调整界面字号，代码区域按比例同步缩放。"
    (TraditionalChinese, FontSizeDescription) =>
      "調整介面字型大小，程式碼區域按比例同步縮放。"
    (Japanese, FontSizeDescription) =>
      "インターフェースの文字サイズを調整します。コードも比例して拡大・縮小されます。"
    (English, NotificationCorner) => "Notification position"
    (Spanish, NotificationCorner) => "Posición de las notificaciones"
    (SimplifiedChinese, NotificationCorner) => "通知位置"
    (TraditionalChinese, NotificationCorner) => "通知位置"
    (Japanese, NotificationCorner) => "通知の位置"
    (English, BottomRight) => "Bottom right"
    (Spanish, BottomRight) => "Inferior derecha"
    (SimplifiedChinese, BottomRight) => "右下角"
    (TraditionalChinese, BottomRight) => "右下角"
    (Japanese, BottomRight) => "右下"
    (English, BottomLeft) => "Bottom left"
    (Spanish, BottomLeft) => "Inferior izquierda"
    (SimplifiedChinese, BottomLeft) => "左下角"
    (TraditionalChinese, BottomLeft) => "左下角"
    (Japanese, BottomLeft) => "左下"
    (English, TopRight) => "Top right"
    (Spanish, TopRight) => "Superior derecha"
    (SimplifiedChinese, TopRight) => "右上角"
    (TraditionalChinese, TopRight) => "右上角"
    (Japanese, TopRight) => "右上"
    (English, TopLeft) => "Top left"
    (Spanish, TopLeft) => "Superior izquierda"
    (SimplifiedChinese, TopLeft) => "左上角"
    (TraditionalChinese, TopLeft) => "左上角"
    (Japanese, TopLeft) => "左上"
    (English, NotificationDescription) =>
      "Corner where in-app alert popups appear."
    (Spanish, NotificationDescription) =>
      "Esquina donde aparecen los avisos emergentes dentro de la aplicación."
    (SimplifiedChinese, NotificationDescription) =>
      "应用内提示弹窗在窗口中的显示位置。"
    (TraditionalChinese, NotificationDescription) =>
      "應用程式內提示彈窗在視窗中的顯示位置。"
    (Japanese, NotificationDescription) =>
      "アプリ内の通知ポップアップを表示するウィンドウの隅。"
    (English, FileTreeLayout) => "File tree"
    (Spanish, FileTreeLayout) => "Árbol de archivos"
    (SimplifiedChinese, FileTreeLayout) => "文件树位置"
    (TraditionalChinese, FileTreeLayout) => "檔案樹位置"
    (Japanese, FileTreeLayout) => "ファイルツリー"
    (English, RightSidebar) => "Right sidebar"
    (Spanish, RightSidebar) => "Barra lateral derecha"
    (SimplifiedChinese, RightSidebar) => "右侧边栏"
    (TraditionalChinese, RightSidebar) => "右側邊欄"
    (Japanese, RightSidebar) => "右サイドバー"
    (English, BottomPanel) => "Bottom panel"
    (Spanish, BottomPanel) => "Panel inferior"
    (SimplifiedChinese, BottomPanel) => "底部面板"
    (TraditionalChinese, BottomPanel) => "底部面板"
    (Japanese, BottomPanel) => "下部パネル"
    (English, FileTreeDescription) =>
      "Where the file tree docks inside the editor panel."
    (Spanish, FileTreeDescription) =>
      "Dónde se acopla el árbol de archivos dentro del panel del editor."
    (SimplifiedChinese, FileTreeDescription) =>
      "文件树在编辑器面板中的停靠位置。"
    (TraditionalChinese, FileTreeDescription) =>
      "檔案樹在編輯器面板中的停靠位置。"
    (Japanese, FileTreeDescription) =>
      "エディターパネル内でファイルツリーを配置する位置。"
    (English, FpsOverlay) => "FPS overlay"
    (Spanish, FpsOverlay) => "Indicador de FPS"
    (SimplifiedChinese, FpsOverlay) => "帧率浮层"
    (TraditionalChinese, FpsOverlay) => "幀率浮層"
    (Japanese, FpsOverlay) => "FPS 表示"
    (English, On) => "On"
    (Spanish, On) => "Activado"
    (SimplifiedChinese, On) => "开启"
    (TraditionalChinese, On) => "開啟"
    (Japanese, On) => "オン"
    (English, Off) => "Off"
    (Spanish, Off) => "Desactivado"
    (SimplifiedChinese, Off) => "关闭"
    (TraditionalChinese, Off) => "關閉"
    (Japanese, Off) => "オフ"
    (English, FpsDescription) =>
      "Display real-time frame rate at the top of the window."
    (Spanish, FpsDescription) =>
      "Muestra la tasa de fotogramas en tiempo real en la parte superior de la ventana."
    (SimplifiedChinese, FpsDescription) =>
      "在窗口顶部显示实时帧率与渲染耗时。"
    (TraditionalChinese, FpsDescription) =>
      "在視窗頂部顯示即時幀率與算繪耗時。"
    (Japanese, FpsDescription) =>
      "ウィンドウ上部にリアルタイムのフレームレートを表示します。"
    (English, RemoteAccess) => "Remote access"
    (Spanish, RemoteAccess) => "Acceso remoto"
    (SimplifiedChinese, RemoteAccess) => "远程访问"
    (TraditionalChinese, RemoteAccess) => "遠端存取"
    (Japanese, RemoteAccess) => "リモートアクセス"
    (English, AppUpdates) => "App updates"
    (Spanish, AppUpdates) => "Actualizaciones de la aplicación"
    (SimplifiedChinese, AppUpdates) => "应用更新"
    (TraditionalChinese, AppUpdates) => "應用程式更新"
    (Japanese, AppUpdates) => "アプリの更新"
    (English, CheckUpdates) => "Check for updates"
    (Spanish, CheckUpdates) => "Buscar actualizaciones"
    (SimplifiedChinese, CheckUpdates) => "检查更新"
    (TraditionalChinese, CheckUpdates) => "檢查更新"
    (Japanese, CheckUpdates) => "更新を確認"
    (English, LoadingSettings) => "Loading runtime settings…"
    (Spanish, LoadingSettings) => "Cargando configuración de ejecución…"
    (SimplifiedChinese, LoadingSettings) => "正在加载运行设置…"
    (TraditionalChinese, LoadingSettings) => "正在載入執行設定…"
    (Japanese, LoadingSettings) => "実行設定を読み込み中…"
    (English, DeepseekKey) => "Enter a DeepSeek API key to start."
    (Spanish, DeepseekKey) =>
      "Introduce una clave de API de DeepSeek para empezar."
    (SimplifiedChinese, DeepseekKey) =>
      "输入 DeepSeek API 密钥以开始使用。"
    (TraditionalChinese, DeepseekKey) =>
      "輸入 DeepSeek API 金鑰以開始使用。"
    (Japanese, DeepseekKey) =>
      "利用を開始するには DeepSeek API キーを入力してください。"
    (English, GlmKey) => "Enter a GLM API key to start."
    (Spanish, GlmKey) => "Introduce una clave de API de GLM para empezar."
    (SimplifiedChinese, GlmKey) => "输入 GLM API 密钥以开始使用。"
    (TraditionalChinese, GlmKey) => "輸入 GLM API 金鑰以開始使用。"
    (Japanese, GlmKey) =>
      "利用を開始するには GLM API キーを入力してください。"
    (English, OpenRouterKey) => "Enter an OpenRouter API key to start."
    (Spanish, OpenRouterKey) =>
      "Introduce una clave de API de OpenRouter para empezar."
    (SimplifiedChinese, OpenRouterKey) =>
      "输入 OpenRouter API 密钥以开始使用。"
    (TraditionalChinese, OpenRouterKey) =>
      "輸入 OpenRouter API 金鑰以開始使用。"
    (Japanese, OpenRouterKey) =>
      "利用を開始するには OpenRouter API キーを入力してください。"
    (English, CustomEndpoint) =>
      "Enter a chat-completions endpoint URL to start."
    (Spanish, CustomEndpoint) =>
      "Introduce la URL de un endpoint de chat-completions para empezar."
    (SimplifiedChinese, CustomEndpoint) =>
      "输入 chat-completions 端点 URL 以开始使用。"
    (TraditionalChinese, CustomEndpoint) =>
      "輸入 chat-completions 端點 URL 以開始使用。"
    (Japanese, CustomEndpoint) =>
      "利用を開始するには chat-completions エンドポイント URL を入力してください。"
    (English, DesktopAppVersion(version)) => "Current version \{version}"
    (Spanish, DesktopAppVersion(version)) => "Versión actual \{version}"
    (SimplifiedChinese, DesktopAppVersion(version)) => "当前版本 \{version}"
    (TraditionalChinese, DesktopAppVersion(version)) =>
      "目前版本 \{version}"
    (Japanese, DesktopAppVersion(version)) =>
      "現在のバージョン \{version}"
    (English, EngineVersion) => "Engine version"
    (Spanish, EngineVersion) => "Versión del motor"
    (SimplifiedChinese, EngineVersion) => "引擎版本"
    (TraditionalChinese, EngineVersion) => "引擎版本"
    (Japanese, EngineVersion) => "エンジンのバージョン"
    (English, LanguageStorageFailed(detail)) =>
      "Could not access the language preference: \{detail}"
    (Spanish, LanguageStorageFailed(detail)) =>
      "No se pudo acceder a la preferencia de idioma: \{detail}"
    (SimplifiedChinese, LanguageStorageFailed(detail)) =>
      "无法访问语言偏好设置：\{detail}"
    (TraditionalChinese, LanguageStorageFailed(detail)) =>
      "無法訪問語言偏好設定：\{detail}"
    (Japanese, LanguageStorageFailed(detail)) =>
      "言語設定にアクセスできません：\{detail}"
    (English, NoCustomModels) => "No custom models yet."
    (Spanish, NoCustomModels) => "Aún no hay modelos personalizados."
    (SimplifiedChinese, NoCustomModels) => "还没有自定义模型。"
    (TraditionalChinese, NoCustomModels) => "還沒有自訂模型。"
    (Japanese, NoCustomModels) =>
      "カスタムモデルはまだありません。"
    (English, ModelId) => "Model ID"
    (Spanish, ModelId) => "ID del modelo"
    (SimplifiedChinese, ModelId) => "模型 ID"
    (TraditionalChinese, ModelId) => "模型 ID"
    (Japanese, ModelId) => "モデル ID"
    (English, ModelIdHint) => "Sent as the request's model name."
    (Spanish, ModelIdHint) =>
      "Se envía como nombre del modelo en la solicitud."
    (SimplifiedChinese, ModelIdHint) => "作为请求中的模型名发送。"
    (TraditionalChinese, ModelIdHint) => "作為請求中的模型名傳送。"
    (Japanese, ModelIdHint) =>
      "リクエストのモデル名として送信されます。"
    (English, ModelIdDuplicate) => "A custom model with this ID already exists."
    (Spanish, ModelIdDuplicate) =>
      "Ya existe un modelo personalizado con este ID."
    (SimplifiedChinese, ModelIdDuplicate) =>
      "已存在相同 ID 的自定义模型。"
    (TraditionalChinese, ModelIdDuplicate) =>
      "已存在相同 ID 的自訂模型。"
    (Japanese, ModelIdDuplicate) =>
      "この ID のカスタムモデルはすでに存在します。"
    (English, ModelName) => "Model display name"
    (Spanish, ModelName) => "Nombre visible del modelo"
    (SimplifiedChinese, ModelName) => "模型展示名称"
    (TraditionalChinese, ModelName) => "模型顯示名稱"
    (Japanese, ModelName) => "モデル表示名"
    (English, ModelNameHint) =>
      "The name shown in the model list; falls back to the model ID when unset."
    (Spanish, ModelNameHint) =>
      "El nombre que se muestra en la lista de modelos; si no se define, se muestra el ID del modelo."
    (SimplifiedChinese, ModelNameHint) =>
      "在模型列表中展示的名称，未设置时默认显示模型 ID。"
    (TraditionalChinese, ModelNameHint) =>
      "在模型列表中顯示的名稱，未設定時預設顯示模型 ID。"
    (Japanese, ModelNameHint) =>
      "モデル一覧に表示される名前です。未設定の場合はモデル ID を表示します。"
    (English, ModelContextWindow) => "Context window"
    (Spanish, ModelContextWindow) => "Ventana de contexto"
    (SimplifiedChinese, ModelContextWindow) => "上下文窗口"
    (TraditionalChinese, ModelContextWindow) => "上下文視窗"
    (Japanese, ModelContextWindow) => "コンテキストウィンドウ"
    (English, ModelContextWindowHint) =>
      "Tokens the model accepts in one request. Leave it blank for the default of 1,000,000; lower it for an endpoint that serves less."
    (Spanish, ModelContextWindowHint) =>
      "Tokens que el modelo acepta en una solicitud. Déjalo vacío para el valor predeterminado de 1.000.000; redúcelo si el endpoint admite menos."
    (SimplifiedChinese, ModelContextWindowHint) =>
      "模型单次请求可接受的 token 数。留空则用默认 1,000,000；若端点支持的上限更小，请调低此值。"
    (TraditionalChinese, ModelContextWindowHint) =>
      "模型單次請求可接受的 token 數。留空則用預設 1,000,000；若端點支援的上限更小，請調低此值。"
    (Japanese, ModelContextWindowHint) =>
      "モデルが1回のリクエストで受け付けるトークン数。空欄なら既定の 1,000,000。エンドポイントが小さい場合は下げてください。"
    (English, ModelContextWindowInvalid) =>
      "Enter a whole number of tokens between 1,024 and 10,000,000."
    (Spanish, ModelContextWindowInvalid) =>
      "Introduce un número entero de tokens entre 1.024 y 10.000.000."
    (SimplifiedChinese, ModelContextWindowInvalid) =>
      "请输入 1,024 到 10,000,000 之间的整数 token 数。"
    (TraditionalChinese, ModelContextWindowInvalid) =>
      "請輸入 1,024 到 10,000,000 之間的整數 token 數。"
    (Japanese, ModelContextWindowInvalid) =>
      "1,024〜10,000,000 の整数を入力してください。"
    (English, AddModel) => "Add model"
    (Spanish, AddModel) => "Añadir modelo"
    (SimplifiedChinese, AddModel) => "添加模型"
    (TraditionalChinese, AddModel) => "新增模型"
    (Japanese, AddModel) => "モデルを追加"
    (English, SaveModel) => "Save"
    (Spanish, SaveModel) => "Guardar"
    (SimplifiedChinese, SaveModel) => "保存"
    (TraditionalChinese, SaveModel) => "儲存"
    (Japanese, SaveModel) => "保存"
    (English, EditModel) => "Edit"
    (Spanish, EditModel) => "Editar"
    (SimplifiedChinese, EditModel) => "编辑"
    (TraditionalChinese, EditModel) => "編輯"
    (Japanese, EditModel) => "編集"
    (English, DeleteModel) => "Delete"
    (Spanish, DeleteModel) => "Eliminar"
    (SimplifiedChinese, DeleteModel) => "删除"
    (TraditionalChinese, DeleteModel) => "刪除"
    (Japanese, DeleteModel) => "削除"
    (English, ModelDeletedNotice) =>
      "This conversation's model was deleted. Add it again in Settings, or pick another model."
    (Spanish, ModelDeletedNotice) =>
      "El modelo de esta conversación se eliminó. Añádelo de nuevo en Ajustes o elige otro."
    (SimplifiedChinese, ModelDeletedNotice) =>
      "本对话使用的模型已被删除。请在设置中重新添加，或换一个模型。"
    (TraditionalChinese, ModelDeletedNotice) =>
      "本對話使用的模型已被刪除。請在設定中重新新增，或換一個模型。"
    (Japanese, ModelDeletedNotice) =>
      "この会話のモデルは削除されました。設定で再追加するか、別のモデルを選んでください。"
    (English, ModelNotOnEndpointNotice) =>
      "This conversation uses a model the custom endpoint does not serve. Pick a saved model, or add one in Settings."
    (Spanish, ModelNotOnEndpointNotice) =>
      "Esta conversación usa un modelo que este endpoint personalizado no sirve. Elige uno de tus modelos guardados o añade uno en Ajustes."
    (SimplifiedChinese, ModelNotOnEndpointNotice) =>
      "本对话使用的模型不在此自定义端点上。请选择一个已保存的模型，或先在设置中添加。"
    (TraditionalChinese, ModelNotOnEndpointNotice) =>
      "本對話使用的模型不在此自訂端點上。請選擇一個已儲存的模型，或先在設定中新增。"
    (Japanese, ModelNotOnEndpointNotice) =>
      "この会話のモデルはこのカスタムエンドポイントでは提供されません。保存済みのモデルを選ぶか、設定で追加してください。"
    (English, ModelNotOnEndpointLabel) => "(Not served here)"
    (Spanish, ModelNotOnEndpointLabel) => "(no disponible aquí)"
    (SimplifiedChinese, ModelNotOnEndpointLabel) => "（此端点不提供）"
    (TraditionalChinese, ModelNotOnEndpointLabel) => "（此端點未提供）"
    (Japanese, ModelNotOnEndpointLabel) =>
      "（このエンドポイントでは未対応）"
    (English, CustomModelsMissingNotice) =>
      "The custom endpoint has no model yet. Add one in Settings to start a conversation."
    (Spanish, CustomModelsMissingNotice) =>
      "El endpoint personalizado aún no tiene ningún modelo. Añade uno en Ajustes para iniciar un chat aquí."
    (SimplifiedChinese, CustomModelsMissingNotice) =>
      "自定义端点还没有任何模型。请先在设置里添加一个，然后开始对话。"
    (TraditionalChinese, CustomModelsMissingNotice) =>
      "自訂端點還沒有任何模型。請先在設定中新增一個，然後開始對話。"
    (Japanese, CustomModelsMissingNotice) =>
      "カスタムエンドポイントにはまだモデルがありません。設定で追加してから会話を始めてください。"
    (English, Balance) => "Balance"
    (Spanish, Balance) => "Saldo"
    (SimplifiedChinese, Balance) => "余额"
    (TraditionalChinese, Balance) => "餘額"
    (Japanese, Balance) => "残高"
    (English, Quota) => "Quota"
    (Spanish, Quota) => "Cuota"
    (SimplifiedChinese, Quota) => "额度"
    (TraditionalChinese, Quota) => "額度"
    (Japanese, Quota) => "利用枠"
    (English, CheckingBalance) => "Checking…"
    (Spanish, CheckingBalance) => "Consultando…"
    (SimplifiedChinese, CheckingBalance) => "正在查询…"
    (TraditionalChinese, CheckingBalance) => "正在查詢…"
    (Japanese, CheckingBalance) => "確認中…"
    (English, BalanceExhausted) => "Not enough for new requests"
    (Spanish, BalanceExhausted) => "No alcanza para nuevas solicitudes"
    (SimplifiedChinese, BalanceExhausted) => "余额不足，新请求将失败"
    (TraditionalChinese, BalanceExhausted) =>
      "餘額不足，新請求將失敗"
    (Japanese, BalanceExhausted) =>
      "残高不足のため新しいリクエストは失敗します"
    (English, QuotaLimitReached) => "Limit reached"
    (Spanish, QuotaLimitReached) => "Límite alcanzado"
    (SimplifiedChinese, QuotaLimitReached) => "已达上限"
    (TraditionalChinese, QuotaLimitReached) => "已達上限"
    (Japanese, QuotaLimitReached) => "上限に達しました"
    (English, QuotaDisabled) => "Proxy access is not enabled for this account"
    (Spanish, QuotaDisabled) =>
      "El acceso al proxy no está habilitado para esta cuenta"
    (SimplifiedChinese, QuotaDisabled) => "此账号未开通代理权限"
    (TraditionalChinese, QuotaDisabled) => "此帳號未開通代理權限"
    (Japanese, QuotaDisabled) =>
      "このアカウントではプロキシ利用が有効になっていません"
    (English, QuotaUnlimited) => "No limit"
    (Spanish, QuotaUnlimited) => "Sin límite"
    (SimplifiedChinese, QuotaUnlimited) => "无上限"
    (TraditionalChinese, QuotaUnlimited) => "無上限"
    (Japanese, QuotaUnlimited) => "上限なし"
    (English, QuotaPeriodFiveHour) => "5h"
    (Spanish, QuotaPeriodFiveHour) => "5 h"
    (SimplifiedChinese, QuotaPeriodFiveHour) => "5小时"
    (TraditionalChinese, QuotaPeriodFiveHour) => "5小時"
    (Japanese, QuotaPeriodFiveHour) => "5時間"
    (English, QuotaPeriodWeekly) => "Week"
    (Spanish, QuotaPeriodWeekly) => "Semana"
    (SimplifiedChinese, QuotaPeriodWeekly) => "本周"
    (TraditionalChinese, QuotaPeriodWeekly) => "本週"
    (Japanese, QuotaPeriodWeekly) => "今週"
    (English, QuotaPeriodMonthly) => "Month"
    (Spanish, QuotaPeriodMonthly) => "Mes"
    (SimplifiedChinese, QuotaPeriodMonthly) => "本月"
    (TraditionalChinese, QuotaPeriodMonthly) => "本月"
    (Japanese, QuotaPeriodMonthly) => "今月"
    (English, QuotaPeriodTotal) => "Total"
    (Spanish, QuotaPeriodTotal) => "Total"
    (SimplifiedChinese, QuotaPeriodTotal) => "总计"
    (TraditionalChinese, QuotaPeriodTotal) => "總計"
    (Japanese, QuotaPeriodTotal) => "合計"
    (English, QuotaAvailableCredits(amount)) => "Available \{amount}"
    (Spanish, QuotaAvailableCredits(amount)) => "Disponible \{amount}"
    (SimplifiedChinese, QuotaAvailableCredits(amount)) =>
      "可用额度 \{amount}"
    (TraditionalChinese, QuotaAvailableCredits(amount)) =>
      "可用額度 \{amount}"
    (Japanese, QuotaAvailableCredits(amount)) => "利用可能 \{amount}"
    (English, QuotaAvailableCreditsWithExpiry(amount, expiry)) =>
      "Available \{amount} (next expiry \{expiry})"
    (Spanish, QuotaAvailableCreditsWithExpiry(amount, expiry)) =>
      "Disponible \{amount} (próximo vencimiento: \{expiry})"
    (SimplifiedChinese, QuotaAvailableCreditsWithExpiry(amount, expiry)) =>
      "可用额度 \{amount}（最近到期 \{expiry}）"
    (TraditionalChinese, QuotaAvailableCreditsWithExpiry(amount, expiry)) =>
      "可用額度 \{amount}（最近到期 \{expiry}）"
    (Japanese, QuotaAvailableCreditsWithExpiry(amount, expiry)) =>
      "利用可能 \{amount}（直近の有効期限 \{expiry}）"
    (English, OpenRouterBalanceDescription) =>
      "What this key may still spend under its credit limit."
    (Spanish, OpenRouterBalanceDescription) =>
      "Lo que esta clave aún puede gastar dentro de su límite de crédito."
    (SimplifiedChinese, OpenRouterBalanceDescription) =>
      "这把密钥在其额度上限内还能使用的金额。"
    (TraditionalChinese, OpenRouterBalanceDescription) =>
      "這把金鑰在其額度上限內還能使用的金額。"
    (Japanese, OpenRouterBalanceDescription) =>
      "このキーのクレジット上限内で残っている利用可能額です。"
    (English, OpenRouterUncapped) =>
      "This key has no credit limit. OpenRouter shows account credits only on its website."
    (Spanish, OpenRouterUncapped) =>
      "Esta clave no tiene límite de crédito. OpenRouter solo muestra los créditos de la cuenta en su sitio web."
    (SimplifiedChinese, OpenRouterUncapped) =>
      "这把密钥未设额度上限。OpenRouter 只在其网站上显示账号余额。"
    (TraditionalChinese, OpenRouterUncapped) =>
      "這把金鑰未設額度上限。OpenRouter 只在其網站上顯示帳號餘額。"
    (Japanese, OpenRouterUncapped) =>
      "このキーにはクレジット上限がありません。アカウントのクレジットは OpenRouter のウェブサイトでのみ確認できます。"
    (English, LowBalanceNotice(provider, amount)) =>
      "Your \{provider} balance is low (\{amount})."
    (Spanish, LowBalanceNotice(provider, amount)) =>
      "Tu saldo de \{provider} es bajo (\{amount})."
    (SimplifiedChinese, LowBalanceNotice(provider, amount)) =>
      "\{provider} 余额偏低（\{amount}）。"
    (TraditionalChinese, LowBalanceNotice(provider, amount)) =>
      "\{provider} 餘額偏低（\{amount}）。"
    (Japanese, LowBalanceNotice(provider, amount)) =>
      "\{provider} の残高が少なくなっています（\{amount}）。"
    (English, ExhaustedBalanceNotice(provider)) =>
      "Your \{provider} balance has run out · New requests will fail."
    (Spanish, ExhaustedBalanceNotice(provider)) =>
      "Tu saldo de \{provider} se agotó; las nuevas solicitudes fallarán."
    (SimplifiedChinese, ExhaustedBalanceNotice(provider)) =>
      "\{provider} 余额已用完，新请求将失败。"
    (TraditionalChinese, ExhaustedBalanceNotice(provider)) =>
      "\{provider} 餘額已用完，新請求將失敗。"
    (Japanese, ExhaustedBalanceNotice(provider)) =>
      "\{provider} の残高がなくなりました。新しいリクエストは失敗します。"
    (English, QuotaDisabledNotice) =>
      "MoonBit 365 proxy access is not enabled for this account."
    (Spanish, QuotaDisabledNotice) =>
      "El acceso al proxy de MoonBit 365 no está habilitado para esta cuenta."
    (SimplifiedChinese, QuotaDisabledNotice) =>
      "此账号未开通 MoonBit 365 代理权限。"
    (TraditionalChinese, QuotaDisabledNotice) =>
      "此帳號未開通 MoonBit 365 代理權限。"
    (Japanese, QuotaDisabledNotice) =>
      "このアカウントでは MoonBit 365 プロキシ利用が有効になっていません。"
    (English, LowCreditsNotice(amount)) =>
      "Your MoonBit 365 credits are low (\{amount} left)."
    (Spanish, LowCreditsNotice(amount)) =>
      "Tus créditos de MoonBit 365 son bajos (quedan \{amount})."
    (SimplifiedChinese, LowCreditsNotice(amount)) =>
      "MoonBit 365 可用额度偏低（剩余 \{amount}）。"
    (TraditionalChinese, LowCreditsNotice(amount)) =>
      "MoonBit 365 可用額度偏低（剩餘 \{amount}）。"
    (Japanese, LowCreditsNotice(amount)) =>
      "MoonBit 365 の利用可能額が少なくなっています（残り \{amount}）。"
    (English, ExhaustedCreditsNotice) =>
      "Your MoonBit 365 credits have run out · New requests will fail."
    (Spanish, ExhaustedCreditsNotice) =>
      "Tus créditos de MoonBit 365 se agotaron; las nuevas solicitudes fallarán."
    (SimplifiedChinese, ExhaustedCreditsNotice) =>
      "MoonBit 365 可用额度已用完，新请求将失败。"
    (TraditionalChinese, ExhaustedCreditsNotice) =>
      "MoonBit 365 可用額度已用完，新請求將失敗。"
    (Japanese, ExhaustedCreditsNotice) =>
      "MoonBit 365 の利用可能額がなくなりました。新しいリクエストは失敗します。"
    (English, LowQuotaNotice(period, amount)) =>
      "Your MoonBit 365 \{period} quota is low (\{amount} left)."
    (Spanish, LowQuotaNotice(period, amount)) =>
      "Tu cuota de MoonBit 365 (\{period}) es baja (quedan \{amount})."
    (SimplifiedChinese, LowQuotaNotice(period, amount)) =>
      "MoonBit 365 \{period}额度偏低（剩余 \{amount}）。"
    (TraditionalChinese, LowQuotaNotice(period, amount)) =>
      "MoonBit 365 \{period}額度偏低（剩餘 \{amount}）。"
    (Japanese, LowQuotaNotice(period, amount)) =>
      "MoonBit 365 の\{period}利用枠が少なくなっています（残り \{amount}）。"
    (English, ExhaustedQuotaNotice(period)) =>
      "Your MoonBit 365 \{period} quota has run out · New requests will fail."
    (Spanish, ExhaustedQuotaNotice(period)) =>
      "Tu cuota de MoonBit 365 (\{period}) se agotó; las nuevas solicitudes fallarán."
    (SimplifiedChinese, ExhaustedQuotaNotice(period)) =>
      "MoonBit 365 \{period}额度已用完，新请求将失败。"
    (TraditionalChinese, ExhaustedQuotaNotice(period)) =>
      "MoonBit 365 \{period}額度已用完，新請求將失敗。"
    (Japanese, ExhaustedQuotaNotice(period)) =>
      "MoonBit 365 の\{period}利用枠に達しました。新しいリクエストは失敗します。"
    (English, ViewBalance) => "Details"
    (Spanish, ViewBalance) => "Detalles"
    (SimplifiedChinese, ViewBalance) => "详情"
    (TraditionalChinese, ViewBalance) => "詳情"
    (Japanese, ViewBalance) => "詳細"
  }
}
