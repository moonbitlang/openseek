// Feature-owned UI messages; both locales are exhaustive.

///|
priv enum UiMessage {
  ExportConversation
  ShareFile
  FileShareDescription
  FileSignInDescription
  OpenShareLink
  CloseLabel
  CloseDialog
  ExportDescription
  ExportDownloadDescription
  SavingLabel
  SavedLabel
  DownloadLabel
  SharingLabel
  ShareLabel
  ChooseSavePath
  UploadingConversation
  PreparingConversation
  ConnectingShare
  RetryingShare
  WaitingForShare
  CompleteBrowserSignIn
  CancelSignIn
  SignInDescription
  SignInLabel
  RetrySignIn
  ShareLink
  CopyClipboard
  LinkCopied
  CopyShareLink
  CannotCopy
}

///|
fn ui(locale : @i18n.Locale, message : UiMessage) -> String {
  match (locale, message) {
    (English, CancelSignIn) => "Cancel sign-in"
    (Spanish, CancelSignIn) => "Cancelar inicio de sesión"
    (SimplifiedChinese, CancelSignIn) => "取消登录"
    (TraditionalChinese, CancelSignIn) => "取消登入"
    (Japanese, CancelSignIn) => "ログインをキャンセル"
    (English, FileSignInDescription) => "Sign in to share this file."
    (Spanish, FileSignInDescription) =>
      "Inicia sesión para compartir este archivo."
    (SimplifiedChinese, FileSignInDescription) => "登录以分享此文件。"
    (TraditionalChinese, FileSignInDescription) => "登入以分享此檔案。"
    (Japanese, FileSignInDescription) =>
      "このファイルを共有するにはログインしてください。"
    (English, ShareFile) => "Share file"
    (Spanish, ShareFile) => "Compartir archivo"
    (SimplifiedChinese, ShareFile) => "分享文件"
    (TraditionalChinese, ShareFile) => "分享檔案"
    (Japanese, ShareFile) => "ファイルを共有"
    (English, FileShareDescription) =>
      "Shares a file snapshot. Anyone with the link can access it."
    (Spanish, FileShareDescription) =>
      "Comparte una copia del archivo. Cualquiera con el enlace podrá verlo."
    (SimplifiedChinese, FileShareDescription) =>
      "分享文件快照，持链接者均可访问。"
    (TraditionalChinese, FileShareDescription) =>
      "分享檔案快照，持連結者均可存取。"
    (Japanese, FileShareDescription) =>
      "ファイルのスナップショットを共有します（リンクを知る全員が閲覧可）。"
    (English, OpenShareLink) => "Open link"
    (Spanish, OpenShareLink) => "Abrir enlace"
    (SimplifiedChinese, OpenShareLink) => "打开链接"
    (TraditionalChinese, OpenShareLink) => "開啟連結"
    (Japanese, OpenShareLink) => "リンクを開く"
    (English, PreparingConversation) => "Preparing conversation…"
    (Spanish, PreparingConversation) => "Preparando conversación…"
    (SimplifiedChinese, PreparingConversation) => "正在准备对话…"
    (TraditionalChinese, PreparingConversation) => "正在準備對話…"
    (Japanese, PreparingConversation) => "チャットを準備中…"
    (English, ConnectingShare) => "Starting upload…"
    (Spanish, ConnectingShare) => "Iniciando la subida…"
    (SimplifiedChinese, ConnectingShare) => "正在开始上传…"
    (TraditionalChinese, ConnectingShare) => "正在開始上傳…"
    (Japanese, ConnectingShare) => "アップロードを開始中…"
    (English, RetryingShare) => "Retrying upload…"
    (Spanish, RetryingShare) => "Reintentando la subida…"
    (SimplifiedChinese, RetryingShare) => "正在重试上传…"
    (TraditionalChinese, RetryingShare) => "正在重試上傳…"
    (Japanese, RetryingShare) => "アップロードを再試行中…"
    (English, WaitingForShare) => "Waiting for share link…"
    (Spanish, WaitingForShare) => "Esperando el enlace compartido…"
    (SimplifiedChinese, WaitingForShare) => "正在等待分享链接…"
    (TraditionalChinese, WaitingForShare) => "正在等待分享連結…"
    (Japanese, WaitingForShare) => "共有リンクを待っています…"
    (English, ExportConversation) => "Export conversation"
    (Spanish, ExportConversation) => "Exportar conversación"
    (SimplifiedChinese, ExportConversation) => "导出对话"
    (TraditionalChinese, ExportConversation) => "匯出對話"
    (Japanese, ExportConversation) => "チャットをエクスポート"
    (English, CloseLabel) => "Close"
    (Spanish, CloseLabel) => "Cerrar"
    (SimplifiedChinese, CloseLabel) => "关闭"
    (TraditionalChinese, CloseLabel) => "關閉"
    (Japanese, CloseLabel) => "閉じる"
    (English, CloseDialog) => "Close export dialog"
    (Spanish, CloseDialog) => "Cerrar diálogo de exportación"
    (SimplifiedChinese, CloseDialog) => "关闭导出对话框"
    (TraditionalChinese, CloseDialog) => "關閉匯出對話方塊"
    (Japanese, CloseDialog) => "エクスポートダイアログを閉じる"
    (English, ExportDescription) =>
      "Download saves HTML. Share uploads HTML & JSON (with tool data); link valid 7 days. Check for sensitive info."
    (Spanish, ExportDescription) =>
      "Descargar guarda HTML. Compartir sube HTML y JSON (con datos de herramientas), válido 7 días. Revisa datos sensibles antes."
    (SimplifiedChinese, ExportDescription) =>
      "下载保存 HTML；分享上传 HTML 和 JSON（含工具数据），链接 7 天有效。请先检查敏感信息。"
    (TraditionalChinese, ExportDescription) =>
      "下載儲存 HTML；分享上傳 HTML 和 JSON（含工具資料），連結 7 天有效。請先檢查敏感資訊。"
    (Japanese, ExportDescription) =>
      "ダウンロードは HTML 保存、共有は HTML・JSON（ツール出力含む）を 7 日間リンク公開。機密情報をご確認ください。"
    (English, ExportDownloadDescription) => "Download saves HTML."
    (Spanish, ExportDownloadDescription) => "Descargar guarda HTML."
    (SimplifiedChinese, ExportDownloadDescription) => "下载保存 HTML。"
    (TraditionalChinese, ExportDownloadDescription) => "下載儲存 HTML。"
    (Japanese, ExportDownloadDescription) =>
      "ダウンロードは HTML を保存します。"
    (English, SavedLabel) => "Saved."
    (Spanish, SavedLabel) => "Guardado."
    (SimplifiedChinese, SavedLabel) => "已保存。"
    (TraditionalChinese, SavedLabel) => "已儲存。"
    (Japanese, SavedLabel) => "保存しました。"
    (English, SavingLabel) => "Saving…"
    (Spanish, SavingLabel) => "Guardando…"
    (SimplifiedChinese, SavingLabel) => "正在保存…"
    (TraditionalChinese, SavingLabel) => "正在儲存…"
    (Japanese, SavingLabel) => "保存中…"
    (English, DownloadLabel) => "Download"
    (Spanish, DownloadLabel) => "Descargar"
    (SimplifiedChinese, DownloadLabel) => "下载"
    (TraditionalChinese, DownloadLabel) => "下載"
    (Japanese, DownloadLabel) => "ダウンロード"
    (English, SharingLabel) => "Sharing…"
    (Spanish, SharingLabel) => "Compartiendo…"
    (SimplifiedChinese, SharingLabel) => "正在分享…"
    (TraditionalChinese, SharingLabel) => "正在分享…"
    (Japanese, SharingLabel) => "共有中…"
    (English, ShareLabel) => "Share"
    (Spanish, ShareLabel) => "Compartir"
    (SimplifiedChinese, ShareLabel) => "分享"
    (TraditionalChinese, ShareLabel) => "分享"
    (Japanese, ShareLabel) => "共有"
    (English, ChooseSavePath) => "Choose where to save the HTML file."
    (Spanish, ChooseSavePath) => "Elige dónde guardar el archivo HTML."
    (SimplifiedChinese, ChooseSavePath) =>
      "选择 HTML 文件的保存位置。"
    (TraditionalChinese, ChooseSavePath) =>
      "選擇 HTML 檔案的儲存位置。"
    (Japanese, ChooseSavePath) =>
      "HTML ファイルの保存先を選択してください。"
    (English, UploadingConversation) => "Processing upload…"
    (Spanish, UploadingConversation) => "Procesando la subida…"
    (SimplifiedChinese, UploadingConversation) => "正在处理上传…"
    (TraditionalChinese, UploadingConversation) => "正在處理上傳…"
    (Japanese, UploadingConversation) => "アップロードを処理中…"
    (English, CompleteBrowserSignIn) =>
      "Complete sign-in in your browser, then click Share."
    (Spanish, CompleteBrowserSignIn) =>
      "Completa el inicio de sesión en el navegador y luego haz clic en Compartir."
    (SimplifiedChinese, CompleteBrowserSignIn) =>
      "在浏览器中完成登录，然后点击“分享”。"
    (TraditionalChinese, CompleteBrowserSignIn) =>
      "在瀏覽器中完成登入，然後點選“分享”。"
    (Japanese, CompleteBrowserSignIn) =>
      "ブラウザーでログインを完了してから「共有」をクリックしてください。"
    (English, SignInDescription) =>
      "Sign in to your OpenSeek server to share this conversation."
    (Spanish, SignInDescription) =>
      "Inicia sesión en tu servidor OpenSeek para compartir esta conversación."
    (SimplifiedChinese, SignInDescription) =>
      "登录 OpenSeek 服务器以分享此对话。"
    (TraditionalChinese, SignInDescription) =>
      "登入 OpenSeek 伺服器以分享此對話。"
    (Japanese, SignInDescription) =>
      "このチャットを共有するには OpenSeek サーバーにログインしてください。"
    (English, SignInLabel) => "Sign in"
    (Spanish, SignInLabel) => "Iniciar sesión"
    (SimplifiedChinese, SignInLabel) => "登录"
    (TraditionalChinese, SignInLabel) => "登入"
    (Japanese, SignInLabel) => "ログイン"
    (English, RetrySignIn) => "Try signing in again"
    (Spanish, RetrySignIn) => "Volver a intentar iniciar sesión"
    (SimplifiedChinese, RetrySignIn) => "重试登录"
    (TraditionalChinese, RetrySignIn) => "重試登入"
    (Japanese, RetrySignIn) => "ログインを再試行"
    (English, ShareLink) => "Share link"
    (Spanish, ShareLink) => "Enlace para compartir"
    (SimplifiedChinese, ShareLink) => "分享链接"
    (TraditionalChinese, ShareLink) => "分享連結"
    (Japanese, ShareLink) => "共有リンク"
    (English, CopyClipboard) => "Copy to clipboard"
    (Spanish, CopyClipboard) => "Copiar al portapapeles"
    (SimplifiedChinese, CopyClipboard) => "复制到剪贴板"
    (TraditionalChinese, CopyClipboard) => "複製到剪貼簿"
    (Japanese, CopyClipboard) => "クリップボードにコピー"
    (English, LinkCopied) => "Share link copied"
    (Spanish, LinkCopied) => "Enlace copiado"
    (SimplifiedChinese, LinkCopied) => "已复制分享链接"
    (TraditionalChinese, LinkCopied) => "已複製分享連結"
    (Japanese, LinkCopied) => "共有リンクをコピーしました"
    (English, CopyShareLink) => "Copy share link"
    (Spanish, CopyShareLink) => "Copiar enlace para compartir"
    (SimplifiedChinese, CopyShareLink) => "复制分享链接"
    (TraditionalChinese, CopyShareLink) => "複製分享連結"
    (Japanese, CopyShareLink) => "共有リンクをコピー"
    (English, CannotCopy) =>
      "Could not copy. Select the link and copy it manually."
    (Spanish, CannotCopy) =>
      "No se pudo copiar. Selecciona el enlace y cópialo manualmente."
    (SimplifiedChinese, CannotCopy) =>
      "无法复制，请选中链接后手动复制。"
    (TraditionalChinese, CannotCopy) =>
      "無法複製，請選取連結後手動複製。"
    (Japanese, CannotCopy) =>
      "コピーできません。リンクを選択して手動でコピーしてください。"
  }
}
