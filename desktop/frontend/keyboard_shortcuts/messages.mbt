// Feature-owned UI messages; all built-in locales are exhaustive.

///|
pub(all) enum Message {
  Title
  CloseLabel
  SettingsDescription
  ViewShortcuts
  FooterTogglePrefix
  FooterToggleSuffix
  FooterClose
  SectionGeneral
  SectionNavigation
  SectionComposer
  NewConversation
  AddProject
  OpenSettings
  KeyboardShortcuts
  IncreaseFontSize
  DecreaseFontSize
  QuickOpenFiles
  QuickOpenSymbols
  SearchWorkspace
  ToggleSidebar
  ToggleRightPanel
  ToggleTerminal
  CloseTabOrTerminal
  SendMessage
  InsertNewline
  AcceptPrediction
  PromptHistory
  MentionFileOrSymbol
  SlashCommands
}

///|
pub fn text(locale : @i18n.Locale, message : Message) -> String {
  match (locale, message) {
    (English, Title) => "Keyboard shortcuts"
    (Spanish, Title) => "Atajos de teclado"
    (SimplifiedChinese, Title) => "快捷键"
    (TraditionalChinese, Title) => "快捷鍵"
    (Japanese, Title) => "キーボードショートカット"
    (English, CloseLabel) => "Close"
    (Spanish, CloseLabel) => "Cerrar"
    (SimplifiedChinese, CloseLabel) => "关闭"
    (TraditionalChinese, CloseLabel) => "關閉"
    (Japanese, CloseLabel) => "閉じる"
    (English, SettingsDescription) =>
      "View navigation, panel, and composer shortcuts."
    (Spanish, SettingsDescription) =>
      "Ver atajos de navegación, paneles y redacción."
    (SimplifiedChinese, SettingsDescription) =>
      "查看导航、面板与输入框的快捷键。"
    (TraditionalChinese, SettingsDescription) =>
      "檢視導覽、面板與輸入框的快捷鍵。"
    (Japanese, SettingsDescription) =>
      "ナビゲーション、パネル、入力欄のショートカットを表示します。"
    (English, ViewShortcuts) => "View shortcuts"
    (Spanish, ViewShortcuts) => "Ver atajos"
    (SimplifiedChinese, ViewShortcuts) => "查看快捷键"
    (TraditionalChinese, ViewShortcuts) => "檢視快捷鍵"
    (Japanese, ViewShortcuts) => "ショートカットを表示"
    (English, FooterTogglePrefix) => "Press"
    (Spanish, FooterTogglePrefix) => "Pulsa"
    (SimplifiedChinese, FooterTogglePrefix) => "随时按"
    (TraditionalChinese, FooterTogglePrefix) => "隨時按"
    (Japanese, FooterTogglePrefix) => ""
    (English, FooterToggleSuffix) => "anytime to toggle"
    (Spanish, FooterToggleSuffix) => "en cualquier momento para abrir o cerrar"
    (SimplifiedChinese, FooterToggleSuffix) => "开关此面板"
    (TraditionalChinese, FooterToggleSuffix) => "開關此面板"
    (Japanese, FooterToggleSuffix) => "でいつでも表示切替"
    (English, FooterClose) => "Close"
    (Spanish, FooterClose) => "Cerrar"
    (SimplifiedChinese, FooterClose) => "关闭"
    (TraditionalChinese, FooterClose) => "關閉"
    (Japanese, FooterClose) => "閉じる"
    (English, SectionGeneral) => "General"
    (Spanish, SectionGeneral) => "General"
    (SimplifiedChinese, SectionGeneral) => "通用"
    (TraditionalChinese, SectionGeneral) => "一般"
    (Japanese, SectionGeneral) => "一般"
    (English, SectionNavigation) => "Navigation & panels"
    (Spanish, SectionNavigation) => "Navegación y paneles"
    (SimplifiedChinese, SectionNavigation) => "导航与面板"
    (TraditionalChinese, SectionNavigation) => "導覽與面板"
    (Japanese, SectionNavigation) => "ナビゲーションとパネル"
    (English, SectionComposer) => "Composer"
    (Spanish, SectionComposer) => "Redacción"
    (SimplifiedChinese, SectionComposer) => "输入与对话"
    (TraditionalChinese, SectionComposer) => "輸入與對話"
    (Japanese, SectionComposer) => "入力とチャット"
    (English, NewConversation) => "New conversation"
    (Spanish, NewConversation) => "Nueva conversación"
    (SimplifiedChinese, NewConversation) => "新建对话"
    (TraditionalChinese, NewConversation) => "新增對話"
    (Japanese, NewConversation) => "新しいチャット"
    (English, AddProject) => "Add project"
    (Spanish, AddProject) => "Añadir proyecto"
    (SimplifiedChinese, AddProject) => "添加项目"
    (TraditionalChinese, AddProject) => "新增專案"
    (Japanese, AddProject) => "プロジェクトを追加"
    (English, OpenSettings) => "Open settings"
    (Spanish, OpenSettings) => "Abrir ajustes"
    (SimplifiedChinese, OpenSettings) => "打开设置"
    (TraditionalChinese, OpenSettings) => "開啟設定"
    (Japanese, OpenSettings) => "設定を開く"
    (English, KeyboardShortcuts) => "Keyboard shortcuts"
    (Spanish, KeyboardShortcuts) => "Atajos de teclado"
    (SimplifiedChinese, KeyboardShortcuts) => "快捷键速查"
    (TraditionalChinese, KeyboardShortcuts) => "快捷鍵總覽"
    (Japanese, KeyboardShortcuts) => "ショートカット一覧"
    (English, IncreaseFontSize) => "Increase font size"
    (Spanish, IncreaseFontSize) => "Aumentar tamaño de fuente"
    (SimplifiedChinese, IncreaseFontSize) => "增大字号"
    (TraditionalChinese, IncreaseFontSize) => "放大字體"
    (Japanese, IncreaseFontSize) => "文字サイズを大きく"
    (English, DecreaseFontSize) => "Decrease font size"
    (Spanish, DecreaseFontSize) => "Reducir tamaño de fuente"
    (SimplifiedChinese, DecreaseFontSize) => "减小字号"
    (TraditionalChinese, DecreaseFontSize) => "縮小字體"
    (Japanese, DecreaseFontSize) => "文字サイズを小さく"
    (English, QuickOpenFiles) => "Quick open files"
    (Spanish, QuickOpenFiles) => "Abrir archivos rápido"
    (SimplifiedChinese, QuickOpenFiles) => "快速打开文件"
    (TraditionalChinese, QuickOpenFiles) => "快速開啟檔案"
    (Japanese, QuickOpenFiles) => "ファイルをクイックオープン"
    (English, QuickOpenSymbols) => "Quick open symbols"
    (Spanish, QuickOpenSymbols) => "Ir a símbolo"
    (SimplifiedChinese, QuickOpenSymbols) => "快速跳转符号"
    (TraditionalChinese, QuickOpenSymbols) => "快速跳轉符號"
    (Japanese, QuickOpenSymbols) => "シンボルへ移動"
    (English, SearchWorkspace) => "Search in workspace"
    (Spanish, SearchWorkspace) => "Buscar en el espacio de trabajo"
    (SimplifiedChinese, SearchWorkspace) => "工作区搜索"
    (TraditionalChinese, SearchWorkspace) => "工作區搜尋"
    (Japanese, SearchWorkspace) => "ワークスペース内を検索"
    (English, ToggleSidebar) => "Toggle sidebar"
    (Spanish, ToggleSidebar) => "Mostrar u ocultar barra lateral"
    (SimplifiedChinese, ToggleSidebar) => "切换左侧边栏"
    (TraditionalChinese, ToggleSidebar) => "切換左側邊欄"
    (Japanese, ToggleSidebar) => "サイドバーを切り替え"
    (English, ToggleRightPanel) => "Toggle right panel"
    (Spanish, ToggleRightPanel) => "Mostrar u ocultar panel derecho"
    (SimplifiedChinese, ToggleRightPanel) => "切换右侧面板"
    (TraditionalChinese, ToggleRightPanel) => "切換右側面板"
    (Japanese, ToggleRightPanel) => "右パネルを切り替え"
    (English, ToggleTerminal) => "Toggle terminal"
    (Spanish, ToggleTerminal) => "Mostrar u ocultar terminal"
    (SimplifiedChinese, ToggleTerminal) => "切换终端"
    (TraditionalChinese, ToggleTerminal) => "切換終端機"
    (Japanese, ToggleTerminal) => "ターミナルを切り替え"
    (English, CloseTabOrTerminal) => "Close tab or terminal"
    (Spanish, CloseTabOrTerminal) => "Cerrar pestaña o terminal"
    (SimplifiedChinese, CloseTabOrTerminal) => "关闭标签页或终端"
    (TraditionalChinese, CloseTabOrTerminal) => "關閉分頁或終端機"
    (Japanese, CloseTabOrTerminal) =>
      "タブまたはターミナルを閉じる"
    (English, SendMessage) => "Send message"
    (Spanish, SendMessage) => "Enviar mensaje"
    (SimplifiedChinese, SendMessage) => "发送消息"
    (TraditionalChinese, SendMessage) => "傳送訊息"
    (Japanese, SendMessage) => "メッセージを送信"
    (English, InsertNewline) => "Insert newline"
    (Spanish, InsertNewline) => "Insertar salto de línea"
    (SimplifiedChinese, InsertNewline) => "换行"
    (TraditionalChinese, InsertNewline) => "換行"
    (Japanese, InsertNewline) => "改行を挿入"
    (English, AcceptPrediction) => "Accept prediction"
    (Spanish, AcceptPrediction) => "Aceptar sugerencia"
    (SimplifiedChinese, AcceptPrediction) => "采纳补全建议"
    (TraditionalChinese, AcceptPrediction) => "套用補全建議"
    (Japanese, AcceptPrediction) => "予測候補を確定"
    (English, PromptHistory) => "Previous / next prompt"
    (Spanish, PromptHistory) => "Mensaje anterior / siguiente"
    (SimplifiedChinese, PromptHistory) => "上/下一条历史输入"
    (TraditionalChinese, PromptHistory) => "上／下一則歷史輸入"
    (Japanese, PromptHistory) => "入力履歴を移動"
    (English, MentionFileOrSymbol) => "Mention files or symbols"
    (Spanish, MentionFileOrSymbol) => "Mencionar archivos o símbolos"
    (SimplifiedChinese, MentionFileOrSymbol) => "引用文件或符号"
    (TraditionalChinese, MentionFileOrSymbol) => "引用檔案或符號"
    (Japanese, MentionFileOrSymbol) => "ファイル・シンボルを参照"
    (English, SlashCommands) => "Run slash command"
    (Spanish, SlashCommands) => "Ejecutar comando"
    (SimplifiedChinese, SlashCommands) => "输入斜杠命令"
    (TraditionalChinese, SlashCommands) => "輸入斜線指令"
    (Japanese, SlashCommands) => "スラッシュコマンド"
  }
}
