// Feature-owned UI messages; all built-in languages are exhaustive.

///|
/// Shared chrome for sidebar sections and projects; never user-authored titles.
pub(all) enum Message {
  SearchConversations
  NoMatchingConversations
  Chats
  CloudSignInHint
  Projects
  CurrentWorkspace
  NewConversation
  New
  Import
  ShowMore
  ShowMoreChats
  MoreActions
  NewProjectConversation
  ProjectDirectoryMissing
  NewProject
  RenameProject
  DeleteProject
  ProjectName
  ImportConversation
  ImportGithub
  WorkspaceSettings
  WorkspaceDefaults
  DetachProject
  DetachDescription
  HideSidebar
  ShowSidebar
  NoProjectChats
  WorkspaceActions
  ConversationActions
  Skills
  Scheduled
  Settings
  RefreshDevices
  ChooseDevice
  Cloud
  NoDevicesOnline
  Refresh
  SignOut
  DownloadApps
  AddDevice
  SearchingMessages
  BodySearchUnavailable
  SearchTitlesOnlyCloud
  SearchMoreMatches
}

///|
/// Translate sidebar chrome without changing stable component identities.
pub fn text(locale : @i18n.Locale, message : Message) -> String {
  match (locale, message) {
    (English, NewProject) => "New project"
    (SimplifiedChinese, NewProject) => "新建项目"
    (TraditionalChinese, NewProject) => "新增專案"
    (Japanese, NewProject) => "新しいプロジェクト"
    (Spanish, NewProject) => "Nuevo proyecto"
    (English, RenameProject) => "Rename project"
    (SimplifiedChinese, RenameProject) => "重命名项目"
    (TraditionalChinese, RenameProject) => "重新命名專案"
    (Japanese, RenameProject) => "プロジェクト名を変更"
    (Spanish, RenameProject) => "Cambiar nombre del proyecto"
    (English, DeleteProject) => "Delete project permanently"
    (SimplifiedChinese, DeleteProject) => "永久删除项目"
    (TraditionalChinese, DeleteProject) => "永久刪除專案"
    (Japanese, DeleteProject) => "プロジェクトを完全に削除"
    (Spanish, DeleteProject) => "Eliminar proyecto permanentemente"
    (English, ProjectName) => "Project name"
    (SimplifiedChinese, ProjectName) => "项目名称"
    (TraditionalChinese, ProjectName) => "專案名稱"
    (Japanese, ProjectName) => "プロジェクト名"
    (Spanish, ProjectName) => "Nombre del proyecto"
    (English, ImportGithub) => "Import from GitHub repository"
    (SimplifiedChinese, ImportGithub) => "从 GitHub 仓库导入"
    (TraditionalChinese, ImportGithub) => "從 GitHub 儲存庫匯入"
    (Japanese, ImportGithub) => "GitHub リポジトリからインポート"
    (Spanish, ImportGithub) => "Importar desde un repositorio de GitHub"
    (English, ImportConversation) => "Import conversation"
    (Spanish, ImportConversation) => "Importar conversación"
    (SimplifiedChinese, ImportConversation) => "导入对话"
    (TraditionalChinese, ImportConversation) => "匯入對話"
    (Japanese, ImportConversation) => "会話をインポート"
    (English, NoMatchingConversations) => "No matching conversations"
    (SimplifiedChinese, NoMatchingConversations) => "未找到匹配的对话"
    (TraditionalChinese, NoMatchingConversations) => "找不到符合的對話"
    (Japanese, NoMatchingConversations) =>
      "一致するチャットはありません"
    (Spanish, NoMatchingConversations) => "No se encontraron conversaciones"
    (English, SearchConversations) => "Search"
    (SimplifiedChinese, SearchConversations) => "搜索"
    (TraditionalChinese, SearchConversations) => "搜尋"
    (Japanese, SearchConversations) => "検索"
    (Spanish, SearchConversations) => "Buscar"
    (English, Chats) => "Chats"
    (Spanish, Chats) => "Conversaciones"
    (SimplifiedChinese, Chats) => "对话"
    (TraditionalChinese, Chats) => "對話"
    (Japanese, Chats) => "チャット"
    (English, CloudSignInHint) => "Sign in to view conversations"
    (Spanish, CloudSignInHint) => "Inicia sesión para ver tus conversaciones"
    (SimplifiedChinese, CloudSignInHint) => "登录后查看对话"
    (TraditionalChinese, CloudSignInHint) => "登入後查看對話"
    (Japanese, CloudSignInHint) => "ログインして会話を表示"
    (English, Projects) => "Projects"
    (Spanish, Projects) => "Proyectos"
    (SimplifiedChinese, Projects) => "项目"
    (TraditionalChinese, Projects) => "專案"
    (Japanese, Projects) => "プロジェクト"
    (English, CurrentWorkspace) => "Current workspace"
    (Spanish, CurrentWorkspace) => "Espacio de trabajo actual"
    (SimplifiedChinese, CurrentWorkspace) => "当前工作区"
    (TraditionalChinese, CurrentWorkspace) => "目前的工作區"
    (Japanese, CurrentWorkspace) => "現在のワークスペース"
    (English, NewConversation) => "New conversation"
    (Spanish, NewConversation) => "Nueva conversación"
    (SimplifiedChinese, NewConversation) => "新建对话"
    (TraditionalChinese, NewConversation) => "新建對話"
    (Japanese, NewConversation) => "新しいチャット"
    (English, New) => "New"
    (Spanish, New) => "Nuevo"
    (SimplifiedChinese, New) => "新建"
    (TraditionalChinese, New) => "新增"
    (Japanese, New) => "新規"
    (English, Import) => "Import"
    (Spanish, Import) => "Importar"
    (SimplifiedChinese, Import) => "导入"
    (TraditionalChinese, Import) => "匯入"
    (Japanese, Import) => "インポート"
    (English, ShowMore) => "Show more"
    (Spanish, ShowMore) => "Mostrar más"
    (SimplifiedChinese, ShowMore) => "显示更多"
    (TraditionalChinese, ShowMore) => "顯示更多"
    (Japanese, ShowMore) => "さらに表示"
    (English, ShowMoreChats) => "Show more chats in this project"
    (Spanish, ShowMoreChats) => "Mostrar más conversaciones de este proyecto"
    (SimplifiedChinese, ShowMoreChats) => "显示此项目中的更多对话"
    (TraditionalChinese, ShowMoreChats) => "顯示此專案中的更多對話"
    (Japanese, ShowMoreChats) =>
      "このプロジェクトのチャットをさらに表示"
    (English, MoreActions) => "More actions"
    (Spanish, MoreActions) => "Más acciones"
    (SimplifiedChinese, MoreActions) => "更多操作"
    (TraditionalChinese, MoreActions) => "更多操作"
    (Japanese, MoreActions) => "その他の操作"
    (English, NewProjectConversation) => "New conversation in this project"
    (Spanish, NewProjectConversation) => "Nueva conversación en este proyecto"
    (SimplifiedChinese, NewProjectConversation) => "在此项目中新建对话"
    (TraditionalChinese, NewProjectConversation) =>
      "在此專案中新建對話"
    (Japanese, NewProjectConversation) =>
      "このプロジェクトで新しいチャットを作成"
    (English, ProjectDirectoryMissing) => "Project directory does not exist"
    (Spanish, ProjectDirectoryMissing) => "El directorio del proyecto no existe"
    (SimplifiedChinese, ProjectDirectoryMissing) => "项目目录不存在"
    (TraditionalChinese, ProjectDirectoryMissing) => "專案目錄不存在"
    (Japanese, ProjectDirectoryMissing) =>
      "プロジェクトディレクトリが存在しません"
    (English, WorkspaceSettings) => "Workspace settings"
    (Spanish, WorkspaceSettings) => "Configuración del espacio de trabajo"
    (SimplifiedChinese, WorkspaceSettings) => "工作区设置"
    (TraditionalChinese, WorkspaceSettings) => "工作區設定"
    (Japanese, WorkspaceSettings) => "ワークスペースの設定"
    (English, WorkspaceDefaults) => "Defaults for new chats in this workspace"
    (Spanish, WorkspaceDefaults) =>
      "Valores predeterminados para nuevas conversaciones en este espacio de trabajo"
    (SimplifiedChinese, WorkspaceDefaults) =>
      "此工作区中新建对话的默认设置"
    (TraditionalChinese, WorkspaceDefaults) =>
      "此工作區中新建對話的預設設定"
    (Japanese, WorkspaceDefaults) =>
      "このワークスペースの新しいチャットの既定設定"
    (English, DetachProject) => "Detach project"
    (Spanish, DetachProject) => "Desvincular proyecto"
    (SimplifiedChinese, DetachProject) => "移除项目"
    (TraditionalChinese, DetachProject) => "移除專案"
    (Japanese, DetachProject) => "プロジェクトを削除"
    (English, DetachDescription) =>
      "Detach this project — its files and sessions stay"
    (Spanish, DetachDescription) =>
      "Desvincular este proyecto; se conservan sus archivos y sesiones"
    (SimplifiedChinese, DetachDescription) =>
      "从列表中移除此项目，保留文件和对话"
    (TraditionalChinese, DetachDescription) =>
      "從列表中移除此專案，保留檔案和對話"
    (Japanese, DetachDescription) =>
      "ファイルとチャットを保持してプロジェクトを一覧から削除"
    (English, HideSidebar) => "Hide sidebar"
    (Spanish, HideSidebar) => "Ocultar barra lateral"
    (SimplifiedChinese, HideSidebar) => "隐藏侧边栏"
    (TraditionalChinese, HideSidebar) => "隱藏側邊欄"
    (Japanese, HideSidebar) => "サイドバーを非表示"
    (English, ShowSidebar) => "Show sidebar"
    (Spanish, ShowSidebar) => "Mostrar barra lateral"
    (SimplifiedChinese, ShowSidebar) => "显示侧边栏"
    (TraditionalChinese, ShowSidebar) => "顯示側邊欄"
    (Japanese, ShowSidebar) => "サイドバーを表示"
    (English, NoProjectChats) => "Conversations"
    (Spanish, NoProjectChats) => "Conversaciones"
    (SimplifiedChinese, NoProjectChats) => "对话"
    (TraditionalChinese, NoProjectChats) => "對話"
    (Japanese, NoProjectChats) => "会話"
    (English, WorkspaceActions) => "Workspace actions"
    (Spanish, WorkspaceActions) => "Acciones del espacio de trabajo"
    (SimplifiedChinese, WorkspaceActions) => "工作区操作"
    (TraditionalChinese, WorkspaceActions) => "工作區操作"
    (Japanese, WorkspaceActions) => "ワークスペースの操作"
    (English, ConversationActions) => "Conversation actions"
    (Spanish, ConversationActions) => "Acciones de la conversación"
    (SimplifiedChinese, ConversationActions) => "对话操作"
    (TraditionalChinese, ConversationActions) => "對話操作"
    (Japanese, ConversationActions) => "チャットの操作"
    (English, Skills) => "Skills"
    (Spanish, Skills) => "Habilidades"
    (SimplifiedChinese, Skills) => "技能"
    (TraditionalChinese, Skills) => "技能"
    (Japanese, Skills) => "スキル"
    (English, Scheduled) => "Scheduled"
    (Spanish, Scheduled) => "Tareas programadas"
    (SimplifiedChinese, Scheduled) => "定时任务"
    (TraditionalChinese, Scheduled) => "定時任務"
    (Japanese, Scheduled) => "スケジュールタスク"
    (English, Settings) => "Settings"
    (Spanish, Settings) => "Configuración"
    (SimplifiedChinese, Settings) => "设置"
    (TraditionalChinese, Settings) => "設定"
    (Japanese, Settings) => "設定"
    (English, ChooseDevice) => "Choose a device"
    (Spanish, ChooseDevice) => "Elegir un dispositivo"
    (SimplifiedChinese, ChooseDevice) => "选择设备"
    (TraditionalChinese, ChooseDevice) => "選擇裝置"
    (Japanese, ChooseDevice) => "デバイスを選択"
    (_, Cloud) => "Cloud"
    (English, NoDevicesOnline) => "No devices online"
    (Spanish, NoDevicesOnline) => "No hay dispositivos en línea"
    (SimplifiedChinese, NoDevicesOnline) => "没有在线设备"
    (TraditionalChinese, NoDevicesOnline) => "沒有線上裝置"
    (Japanese, NoDevicesOnline) =>
      "オンラインのデバイスはありません"
    (English, RefreshDevices) => "Refresh the device list"
    (Spanish, RefreshDevices) => "Actualizar la lista de dispositivos"
    (SimplifiedChinese, RefreshDevices) => "刷新设备列表"
    (TraditionalChinese, RefreshDevices) => "重新整理裝置列表"
    (Japanese, RefreshDevices) => "デバイス一覧を更新"
    (English, Refresh) => "Refresh"
    (Spanish, Refresh) => "Actualizar"
    (SimplifiedChinese, Refresh) => "刷新"
    (TraditionalChinese, Refresh) => "重新整理"
    (Japanese, Refresh) => "更新"
    (English, SignOut) => "Sign out"
    (Spanish, SignOut) => "Cerrar sesión"
    (SimplifiedChinese, SignOut) => "退出登录"
    (TraditionalChinese, SignOut) => "退出登入"
    (Japanese, SignOut) => "ログアウト"
    (English, DownloadApps) => "Download apps"
    (Spanish, DownloadApps) => "Descargar las apps"
    (SimplifiedChinese, DownloadApps) => "下载客户端"
    (TraditionalChinese, DownloadApps) => "下載用戶端"
    (Japanese, DownloadApps) => "アプリをダウンロード"
    (English, AddDevice) => "Add a device"
    (Spanish, AddDevice) => "Añadir un dispositivo"
    (SimplifiedChinese, AddDevice) => "添加设备"
    (TraditionalChinese, AddDevice) => "新增裝置"
    (Japanese, AddDevice) => "デバイスを追加"
    (English, SearchingMessages) => "Searching messages…"
    (Spanish, SearchingMessages) => "Buscando en mensajes…"
    (SimplifiedChinese, SearchingMessages) => "正在搜索消息内容…"
    (TraditionalChinese, SearchingMessages) => "正在搜尋訊息內容…"
    (Japanese, SearchingMessages) => "メッセージを検索中…"
    (English, BodySearchUnavailable) => "Message search unavailable"
    (Spanish, BodySearchUnavailable) => "Búsqueda de mensajes no disponible"
    (SimplifiedChinese, BodySearchUnavailable) => "消息搜索不可用"
    (TraditionalChinese, BodySearchUnavailable) => "訊息搜尋無法使用"
    (Japanese, BodySearchUnavailable) =>
      "メッセージ検索を利用できません"
    (English, SearchTitlesOnlyCloud) => "Searching titles only (Cloud)"
    (Spanish, SearchTitlesOnlyCloud) => "Buscando solo títulos (Cloud)"
    (SimplifiedChinese, SearchTitlesOnlyCloud) =>
      "仅搜索标题（云端对话）"
    (TraditionalChinese, SearchTitlesOnlyCloud) =>
      "僅搜尋標題（雲端對話）"
    (Japanese, SearchTitlesOnlyCloud) =>
      "タイトルのみを検索中（Cloud）"
    (English, SearchMoreMatches) =>
      "Showing top matches — refine your search for more"
    (Spanish, SearchMoreMatches) =>
      "Mostrando los primeros resultados — afina tu búsqueda para ver más"
    (SimplifiedChinese, SearchMoreMatches) =>
      "仅显示靠前的匹配项 — 缩小关键词以查看更多"
    (TraditionalChinese, SearchMoreMatches) =>
      "僅顯示靠前的比對結果 — 縮小關鍵字以查看更多"
    (Japanese, SearchMoreMatches) =>
      "上位の一致を表示中 — さらに絞り込んで検索してください"
  }
}
