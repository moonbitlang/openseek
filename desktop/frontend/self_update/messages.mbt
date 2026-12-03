// Feature-owned UI messages; all built-in languages are exhaustive.

///|
priv enum Message {
  UpdateLabel
  RestartingLabel
  RestartToUpdateLabel
  DownloadingPercent(Int32)
  Downloading
  UpdateServer(String)
  UpdateReply(String)
  RestartQuestion(String)
  InterruptForUpdate
  KeepWorking
  RestartNow
}

///|
fn text(locale : @i18n.Locale, message : Message) -> String {
  match (locale, message) {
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
    (English, DownloadingPercent(percent)) => "Downloading \{percent}%"
    (Spanish, DownloadingPercent(percent)) => "Descargando \{percent}%"
    (SimplifiedChinese, DownloadingPercent(percent)) =>
      "正在下载 \{percent}%"
    (TraditionalChinese, DownloadingPercent(percent)) =>
      "正在下載 \{percent}%"
    (Japanese, DownloadingPercent(percent)) =>
      "ダウンロード中 \{percent}%"
    (English, Downloading) => "Downloading…"
    (Spanish, Downloading) => "Descargando…"
    (SimplifiedChinese, Downloading) => "正在下载…"
    (TraditionalChinese, Downloading) => "正在下載…"
    (Japanese, Downloading) => "ダウンロード中…"
    (English, UpdateServer(reason)) =>
      "Could not reach the update server: \{reason}"
    (Spanish, UpdateServer(reason)) =>
      "No se pudo conectar con el servidor de actualizaciones: \{reason}"
    (SimplifiedChinese, UpdateServer(reason)) =>
      "无法连接更新服务器：\{reason}"
    (TraditionalChinese, UpdateServer(reason)) =>
      "無法連線更新伺服器：\{reason}"
    (Japanese, UpdateServer(reason)) =>
      "更新サーバーに接続できません：\{reason}"
    (English, UpdateReply(reason)) =>
      "The update server answered unusably: \{reason}"
    (Spanish, UpdateReply(reason)) =>
      "El servidor de actualizaciones devolvió una respuesta no válida: \{reason}"
    (SimplifiedChinese, UpdateReply(reason)) =>
      "更新服务器返回了无效响应：\{reason}"
    (TraditionalChinese, UpdateReply(reason)) =>
      "更新伺服器返回了無效響應：\{reason}"
    (Japanese, UpdateReply(reason)) =>
      "更新サーバーが無効な応答を返しました：\{reason}"
    (English, RestartQuestion(version)) => "Restart into \{version}?"
    (Spanish, RestartQuestion(version)) => "¿Reiniciar en \{version}?"
    (SimplifiedChinese, RestartQuestion(version)) => "重启至 \{version}？"
    (TraditionalChinese, RestartQuestion(version)) => "重啟至 \{version}？"
    (Japanese, RestartQuestion(version)) =>
      "再起動して \{version} に更新しますか？"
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
  }
}
