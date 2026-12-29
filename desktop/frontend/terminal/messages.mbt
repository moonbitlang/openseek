// Feature-owned UI messages; both locales are exhaustive.

///|
priv enum UiMessage {
  CloseTerminal
  TerminalLabel
  NewTerminal
  WaitingPlacement
  MissingWorktree
  NoWorkspaceDirectory
  HideTerminal
  ShowTerminal
  MaximizeTerminal
  RestoreTerminal
  ConnectionClosed
  ConnectionFailed(String?)
}

///|
fn ui(locale : @i18n.Locale, message : UiMessage) -> String {
  match (locale, message) {
    (English, ConnectionFailed(reason)) =>
      reason.map_or(
        "Unable to establish a terminal connection. Open a new terminal to retry.",
        reason => "Terminal connection failed: \{reason}",
      )
    (Spanish, ConnectionFailed(reason)) =>
      reason.map_or(
        "No se pudo establecer la conexión del terminal. Abre un nuevo terminal para volver a intentarlo.",
        reason => "Error de conexión del terminal: \{reason}",
      )
    (SimplifiedChinese, ConnectionFailed(reason)) =>
      reason.map_or("无法建立终端连接。请新建终端重试。", reason => {
        "终端连接失败：\{reason}"
      })
    (TraditionalChinese, ConnectionFailed(reason)) =>
      reason.map_or("無法建立終端連線。請建立新終端重試。", reason => {
        "終端連線失敗：\{reason}"
      })
    (Japanese, ConnectionFailed(reason)) =>
      reason.map_or(
        "ターミナルに接続できませんでした。新しいターミナルを開いて再試行してください。",
        reason => "ターミナル接続に失敗しました：\{reason}",
      )
    (English, ConnectionClosed) =>
      "Terminal connection closed. Open a new terminal to continue."
    (Spanish, ConnectionClosed) =>
      "La conexión del terminal se ha cerrado. Abre un nuevo terminal para continuar."
    (SimplifiedChinese, ConnectionClosed) =>
      "终端连接已关闭。请新建终端以继续。"
    (TraditionalChinese, ConnectionClosed) =>
      "終端連線已關閉。請建立新終端以繼續。"
    (Japanese, ConnectionClosed) =>
      "ターミナル接続が閉じられました。続けるには新しいターミナルを開いてください。"
    (English, MaximizeTerminal) => "Maximize terminal"
    (Spanish, MaximizeTerminal) => "Maximizar terminal"
    (SimplifiedChinese, MaximizeTerminal) => "最大化终端"
    (TraditionalChinese, MaximizeTerminal) => "最大化終端"
    (Japanese, MaximizeTerminal) => "ターミナルを最大化"
    (English, RestoreTerminal) => "Restore terminal size"
    (Spanish, RestoreTerminal) => "Restaurar tamaño de terminal"
    (SimplifiedChinese, RestoreTerminal) => "还原终端大小"
    (TraditionalChinese, RestoreTerminal) => "還原終端大小"
    (Japanese, RestoreTerminal) => "ターミナルのサイズを元に戻す"
    (English, CloseTerminal) => "Close terminal"
    (Spanish, CloseTerminal) => "Cerrar terminal"
    (SimplifiedChinese, CloseTerminal) => "关闭终端"
    (TraditionalChinese, CloseTerminal) => "關閉終端"
    (Japanese, CloseTerminal) => "ターミナルを閉じる"
    (English, TerminalLabel) => "Terminal"
    (Spanish, TerminalLabel) => "Terminal"
    (SimplifiedChinese, TerminalLabel) => "终端"
    (TraditionalChinese, TerminalLabel) => "終端"
    (Japanese, TerminalLabel) => "ターミナル"
    (English, NewTerminal) => "New terminal in this workspace"
    (Spanish, NewTerminal) => "Nueva terminal en este espacio de trabajo"
    (SimplifiedChinese, NewTerminal) => "在此工作区新建终端"
    (TraditionalChinese, NewTerminal) => "在此工作區新建終端"
    (Japanese, NewTerminal) =>
      "このワークスペースで新しいターミナルを開く"
    (English, WaitingPlacement) => "Waiting for workspace placement…"
    (Spanish, WaitingPlacement) =>
      "Esperando la ubicación del espacio de trabajo…"
    (SimplifiedChinese, WaitingPlacement) => "正在等待工作区就绪…"
    (TraditionalChinese, WaitingPlacement) => "正在等待工作區就緒…"
    (Japanese, WaitingPlacement) =>
      "ワークスペースの準備を待機中…"
    (English, MissingWorktree) => "Worktree checkout is missing"
    (Spanish, MissingWorktree) => "Falta la copia de trabajo del worktree"
    (SimplifiedChinese, MissingWorktree) => "工作树检出目录缺失"
    (TraditionalChinese, MissingWorktree) => "工作樹檢出目錄缺失"
    (Japanese, MissingWorktree) =>
      "ワークツリーのチェックアウトがありません"
    (English, NoWorkspaceDirectory) =>
      "Send a message or select a project to open a terminal"
    (Spanish, NoWorkspaceDirectory) =>
      "Envía un mensaje o selecciona un proyecto para abrir un terminal"
    (SimplifiedChinese, NoWorkspaceDirectory) =>
      "发送消息或选择项目后可打开终端"
    (TraditionalChinese, NoWorkspaceDirectory) =>
      "傳送訊息或選擇專案後可開啟終端"
    (Japanese, NoWorkspaceDirectory) =>
      "メッセージを送信するかプロジェクトを選択するとターミナルを開けます"
    (English, HideTerminal) => "Hide terminal"
    (Spanish, HideTerminal) => "Ocultar terminal"
    (SimplifiedChinese, HideTerminal) => "隐藏终端"
    (TraditionalChinese, HideTerminal) => "隱藏終端"
    (Japanese, HideTerminal) => "ターミナルを非表示"
    (English, ShowTerminal) => "Show terminal"
    (Spanish, ShowTerminal) => "Mostrar terminal"
    (SimplifiedChinese, ShowTerminal) => "显示终端"
    (TraditionalChinese, ShowTerminal) => "顯示終端"
    (Japanese, ShowTerminal) => "ターミナルを表示"
  }
}

///|
pub fn toggle_title(locale : @i18n.Locale, open~ : Bool) -> String {
  @keyboard_shortcuts.terminal_hint(
    locale,
    ui(locale, if open { HideTerminal } else { ShowTerminal }),
    is_apple=@interop.browser_is_apple(),
  )
}

///|
pub fn no_workspace_title(locale : @i18n.Locale) -> String {
  ui(locale, NoWorkspaceDirectory)
}
