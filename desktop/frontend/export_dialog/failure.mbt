///|
#derive(Eq)
pub(all) enum Failure {
  Cloud(@cloud.Failure)
  Bridge(@interop.BridgeProblem)
  Diagnostic(String)
  SignInChanged
  ShareAuthorizationHttp(Int32)
  InvalidUploadPermission
  DownloadFromFilePanel
  SignInToExport
  AccountSignInExpired
  LocalConversationSharingUnavailable
  LocalFileSharingUnavailable
}

///|
pub extend Failure with Eq::{equal, not_equal}

///|
fn Failure::text(self : Failure, locale : @i18n.Locale) -> String {
  match (locale, self) {
    (_, Cloud(failure)) => failure.text(locale)
    (_, Bridge(problem)) => problem.text(locale)
    (_, Diagnostic(detail)) => detail
    (English, SignInChanged) => "Sign-in changed. Share again."
    (Spanish, SignInChanged) => "La sesión cambió. Comparte de nuevo."
    (SimplifiedChinese, SignInChanged) =>
      "登录状态已变更，请重新分享。"
    (TraditionalChinese, SignInChanged) =>
      "登入狀態已變更，請重新分享。"
    (Japanese, SignInChanged) =>
      "ログイン状態が変わりました。再共有してください。"
    (English, ShareAuthorizationHttp(status)) =>
      "Share setup failed (HTTP \{status}). Try again."
    (Spanish, ShareAuthorizationHttp(status)) =>
      "Error al preparar el enlace (HTTP \{status}). Inténtalo de nuevo."
    (SimplifiedChinese, ShareAuthorizationHttp(status)) =>
      "准备分享失败（HTTP \{status}），请重试。"
    (TraditionalChinese, ShareAuthorizationHttp(status)) =>
      "準備分享失敗（HTTP \{status}），請重試。"
    (Japanese, ShareAuthorizationHttp(status)) =>
      "共有の準備に失敗（HTTP \{status}）。再試行してください。"
    (English, InvalidUploadPermission) => "Invalid share upload permission."
    (Spanish, InvalidUploadPermission) =>
      "El permiso de subida para compartir no es válido."
    (SimplifiedChinese, InvalidUploadPermission) =>
      "分享上传权限无效。"
    (TraditionalChinese, InvalidUploadPermission) =>
      "分享上傳權限無效。"
    (Japanese, InvalidUploadPermission) =>
      "共有アップロードの権限が無効です。"
    (English, DownloadFromFilePanel) => "Download files from the file panel."
    (Spanish, DownloadFromFilePanel) =>
      "Descarga los archivos desde el panel de archivos."
    (SimplifiedChinese, DownloadFromFilePanel) =>
      "请从文件面板下载文件。"
    (TraditionalChinese, DownloadFromFilePanel) =>
      "請從檔案面板下載檔案。"
    (Japanese, DownloadFromFilePanel) =>
      "ファイルパネルからファイルをダウンロードしてください。"
    (English, SignInToExport) => "Sign in to export Cloud history."
    (Spanish, SignInToExport) =>
      "Inicia sesión para exportar el historial de Cloud."
    (SimplifiedChinese, SignInToExport) => "请登录以导出云端历史。"
    (TraditionalChinese, SignInToExport) => "請登入以匯出雲端記錄。"
    (Japanese, SignInToExport) =>
      "クラウドの履歴をエクスポートするにはログインしてください。"
    (English, AccountSignInExpired) => "Your account sign-in expired."
    (Spanish, AccountSignInExpired) => "Tu sesión ha caducado."
    (SimplifiedChinese, AccountSignInExpired) => "账户登录已过期。"
    (TraditionalChinese, AccountSignInExpired) => "帳戶登入已過期。"
    (Japanese, AccountSignInExpired) =>
      "アカウントのログインが期限切れです。"
    (English, LocalConversationSharingUnavailable) =>
      "Sharing unavailable in local debug console. Use MoonBit365Dev.app or the hosted console, or download."
    (Spanish, LocalConversationSharingUnavailable) =>
      "No se puede compartir en la consola local. Usa MoonBit365Dev.app o la consola web, o descarga la conversación."
    (SimplifiedChinese, LocalConversationSharingUnavailable) =>
      "本机调试控制台不支持分享，请改用 MoonBit365Dev.app 或托管浏览器控制台，或直接下载。"
    (TraditionalChinese, LocalConversationSharingUnavailable) =>
      "本機偵錯主控台不支援分享，請改用 MoonBit365Dev.app 或託管瀏覽器主控台，或直接下載。"
    (Japanese, LocalConversationSharingUnavailable) =>
      "ローカルデバッグコンソールでは共有不可。MoonBit365Dev.app やホスト版コンソールを使うか、ダウンロードしてください。"
    (English, LocalFileSharingUnavailable) =>
      "Sharing unavailable in local debug console. Use MoonBit365Dev.app or the hosted console."
    (Spanish, LocalFileSharingUnavailable) =>
      "No se puede compartir en la consola local. Usa MoonBit365Dev.app o la consola web."
    (SimplifiedChinese, LocalFileSharingUnavailable) =>
      "本机调试控制台不支持分享，请改用 MoonBit365Dev.app 或托管浏览器控制台。"
    (TraditionalChinese, LocalFileSharingUnavailable) =>
      "本機偵錯主控台不支援分享，請改用 MoonBit365Dev.app 或託管瀏覽器主控台。"
    (Japanese, LocalFileSharingUnavailable) =>
      "ローカルデバッグコンソールでは共有不可。MoonBit365Dev.app やホスト版コンソールを使用してください。"
  }
}
