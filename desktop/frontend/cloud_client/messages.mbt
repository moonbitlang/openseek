///|
pub fn Failure::text(self : Failure, locale : @i18n.Locale) -> String {
  let max_image_mib = @protocol.MaxImageBytes / 1024 / 1024
  match (locale, self) {
    (English, Unauthorized) =>
      "Your account sign-in expired. Sign in again to continue."
    (SimplifiedChinese, Unauthorized) =>
      "账户登录已过期。请重新登录以继续。"
    (TraditionalChinese, Unauthorized) =>
      "帳戶登入已過期。請重新登入以繼續。"
    (Japanese, Unauthorized) =>
      "アカウントのログインが期限切れです。続行するには再度ログインしてください。"
    (Spanish, Unauthorized) =>
      "Tu sesión ha caducado. Vuelve a iniciar sesión para continuar."
    (English, Busy) =>
      "This conversation is already generating. Loading its history…"
    (SimplifiedChinese, Busy) =>
      "此对话正在生成回复，历史记录加载中…"
    (TraditionalChinese, Busy) =>
      "此對話正在產生回覆，歷史記錄載入中…"
    (Japanese, Busy) =>
      "この会話はすでに生成中です。履歴を読み込み中…"
    (Spanish, Busy) =>
      "Esta conversación ya está generando una respuesta. Cargando su historial…"
    (English, WorktreeUnavailable) =>
      "Worktree unavailable. Reopen the conversation to retry."
    (SimplifiedChinese, WorktreeUnavailable) =>
      "工作树不可用，请重新打开对话重试。"
    (TraditionalChinese, WorktreeUnavailable) =>
      "工作樹無法使用，請重新開啟對話再試。"
    (Japanese, WorktreeUnavailable) =>
      "ワークツリーを利用できません。会話を開き直してください。"
    (Spanish, WorktreeUnavailable) =>
      "El árbol de trabajo no está disponible. Vuelve a abrir la conversación."
    (English, WorktreeCreationFailed) =>
      "Couldn’t create the worktree. Check the project’s Git status and try again."
    (SimplifiedChinese, WorktreeCreationFailed) =>
      "无法创建工作树。请检查项目的 Git 状态后重试。"
    (TraditionalChinese, WorktreeCreationFailed) =>
      "無法建立工作樹。請檢查專案的 Git 狀態後重試。"
    (Japanese, WorktreeCreationFailed) =>
      "ワークツリーを作成できませんでした。プロジェクトの Git の状態を確認して再試行してください。"
    (Spanish, WorktreeCreationFailed) =>
      "No se pudo crear el worktree. Comprueba el estado de Git del proyecto y vuelve a intentarlo."
    (English, Http(status)) => "Cloud answered HTTP \{status}. Try again."
    (SimplifiedChinese, Http(status)) =>
      "云端返回 HTTP \{status}。请重试。"
    (TraditionalChinese, Http(status)) =>
      "雲端回傳 HTTP \{status}。請重試。"
    (Japanese, Http(status)) =>
      "クラウドが HTTP \{status} を返しました。再試行してください。"
    (Spanish, Http(status)) =>
      "Cloud respondió con HTTP \{status}. Inténtalo de nuevo."
    (English, Unreachable) =>
      "Cloud is unreachable. Check your connection and try again."
    (SimplifiedChinese, Unreachable) =>
      "无法连接云端。请检查网络连接后重试。"
    (TraditionalChinese, Unreachable) =>
      "無法連線至雲端。請檢查網路連線後重試。"
    (Japanese, Unreachable) =>
      "クラウドに接続できません。接続を確認して再試行してください。"
    (Spanish, Unreachable) =>
      "No se puede conectar con Cloud. Comprueba tu conexión e inténtalo de nuevo."
    (English, Malformed) => "Cloud returned an invalid response. Try again."
    (SimplifiedChinese, Malformed) =>
      "云端返回了无效响应。请重试。"
    (TraditionalChinese, Malformed) =>
      "雲端回傳了無效回應。請重試。"
    (Japanese, Malformed) =>
      "クラウドが無効な応答を返しました。再試行してください。"
    (Spanish, Malformed) =>
      "Cloud devolvió una respuesta no válida. Inténtalo de nuevo."
    (English, ExportUnavailable) =>
      "This conversation has no complete original log to export."
    (SimplifiedChinese, ExportUnavailable) =>
      "此对话没有可导出的完整原始日志。"
    (TraditionalChinese, ExportUnavailable) =>
      "此對話沒有可匯出的完整原始記錄。"
    (Japanese, ExportUnavailable) =>
      "この会話にはエクスポートできる完全な元のログがありません。"
    (Spanish, ExportUnavailable) =>
      "Esta conversación no tiene un registro original completo para exportar."
    (_, SignInFailed(detail)) | (_, RemoteMessage(detail)) => detail
    (English, InvalidImage) =>
      "Choose a valid PNG, JPEG, GIF or WebP image up to \{max_image_mib} MiB."
    (SimplifiedChinese, InvalidImage) =>
      "请选择不超过 \{max_image_mib} MiB 的有效 PNG、JPEG、GIF 或 WebP 图片。"
    (TraditionalChinese, InvalidImage) =>
      "請選擇不超過 \{max_image_mib} MiB 的有效 PNG、JPEG、GIF 或 WebP 圖片。"
    (Japanese, InvalidImage) =>
      "\{max_image_mib} MiB 以下の有効な PNG、JPEG、GIF、WebP 画像を選択してください。"
    (Spanish, InvalidImage) =>
      "Elige una imagen PNG, JPEG, GIF o WebP válida de hasta \{max_image_mib} MiB."
  }
}
