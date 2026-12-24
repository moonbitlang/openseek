///|
#derive(Eq)
pub(all) enum AttachmentFailure {
  Cloud(@cloud_client.Failure)
  Bridge(@interop.BridgeProblem)
  Image(@image_input.Failure)
  Refused(@protocol.AttachmentRefusal)
  WorkspaceRequired
}

///|
fn attachment_refusal_text(
  refusal : @protocol.AttachmentRefusal,
  locale : @i18n.Locale,
) -> String {
  match (locale, refusal) {
    (English, WorkspaceUnavailable) =>
      "This conversation has no accessible workspace"
    (SimplifiedChinese, WorkspaceUnavailable) =>
      "当前对话没有可用的工作区"
    (TraditionalChinese, WorkspaceUnavailable) =>
      "目前對話沒有可用的工作區"
    (Japanese, WorkspaceUnavailable) =>
      "この会話にはアクセス可能なワークスペースがありません"
    (Spanish, WorkspaceUnavailable) =>
      "Esta conversación no tiene un espacio de trabajo accesible"
    (English, NotAFile) => "Only files can be attached"
    (SimplifiedChinese, NotAFile) =>
      "仅支持添加文件，不支持文件夹"
    (TraditionalChinese, NotAFile) =>
      "僅支援新增檔案，不支援資料夾"
    (Japanese, NotAFile) => "ファイルのみ添付できます"
    (Spanish, NotAFile) => "Solo se pueden adjuntar archivos"
    (English, NotFound) => "Attachment file not found"
    (SimplifiedChinese, NotFound) => "找不到该附件文件"
    (TraditionalChinese, NotFound) => "找不到該附件檔案"
    (Japanese, NotFound) => "添付ファイルが見つかりません"
    (Spanish, NotFound) => "No se encontró el archivo adjunto"
    (English, AccessDenied) => "Permission denied while accessing attachment"
    (SimplifiedChinese, AccessDenied) => "没有权限读取或保存该附件"
    (TraditionalChinese, AccessDenied) => "沒有權限讀取或儲存該附件"
    (Japanese, AccessDenied) =>
      "添付ファイルへのアクセス権限がありません"
    (Spanish, AccessDenied) => "Permiso denegado al acceder al archivo adjunto"
    (English, EmptyFile) => "Cannot attach an empty file"
    (SimplifiedChinese, EmptyFile) => "无法添加空文件"
    (TraditionalChinese, EmptyFile) => "無法新增空檔案"
    (Japanese, EmptyFile) => "空のファイルは添付できません"
    (Spanish, EmptyFile) => "No se puede adjuntar un archivo vacío"
    (English, FileTooLarge) => "Attachments must be 20 MiB or smaller"
    (SimplifiedChinese, FileTooLarge) => "附件大小不能超过 20 MiB"
    (TraditionalChinese, FileTooLarge) => "附件大小不能超過 20 MiB"
    (Japanese, FileTooLarge) =>
      "添付ファイルは 20 MiB 以下にしてください"
    (Spanish, FileTooLarge) =>
      "Los archivos adjuntos deben medir 20 MiB o menos"
    (English, InvalidFileName) => "Attachment filename is not supported"
    (SimplifiedChinese, InvalidFileName) =>
      "附件文件名包含不支持的字符"
    (TraditionalChinese, InvalidFileName) =>
      "附件檔案名稱包含不支援的字元"
    (Japanese, InvalidFileName) =>
      "添付ファイル名に使用できない文字が含まれています"
    (Spanish, InvalidFileName) =>
      "El nombre del archivo adjunto no es compatible"
    (English, InvalidBytes) => "Attachment data could not be decoded"
    (SimplifiedChinese, InvalidBytes) => "附件内容解析失败"
    (TraditionalChinese, InvalidBytes) => "附件內容解析失敗"
    (Japanese, InvalidBytes) =>
      "添付データを読み込めませんでした"
    (Spanish, InvalidBytes) =>
      "No se pudieron decodificar los datos del archivo adjunto"
    (English, WorkspacePathEscapes) =>
      "Attachment folder points outside the workspace"
    (SimplifiedChinese, WorkspacePathEscapes) =>
      "附件目录指向工作区外部，无法写入"
    (TraditionalChinese, WorkspacePathEscapes) =>
      "附件目錄指向工作區外部，無法寫入"
    (Japanese, WorkspacePathEscapes) =>
      "添付先フォルダーがワークスペース外を指しています"
    (Spanish, WorkspacePathEscapes) =>
      "La carpeta de adjuntos apunta fuera del espacio de trabajo"
    (English, Other(detail)) => "Could not attach file: \{detail}"
    (SimplifiedChinese, Other(detail)) => "添加附件失败：\{detail}"
    (TraditionalChinese, Other(detail)) => "新增附件失敗：\{detail}"
    (Japanese, Other(detail)) =>
      "ファイルを添付できませんでした：\{detail}"
    (Spanish, Other(detail)) => "No se pudo adjuntar el archivo: \{detail}"
  }
}

///|
fn generic_attachment_failure(locale : @i18n.Locale) -> String {
  match locale {
    English => "Could not attach file. Please try again"
    SimplifiedChinese => "添加附件失败，请重试"
    TraditionalChinese => "新增附件失敗，請重試"
    Japanese =>
      "ファイルを添付できませんでした。もう一度お試しください"
    Spanish => "No se pudo adjuntar el archivo. Inténtalo de nuevo"
  }
}

///|
fn AttachmentFailure::text(
  self : AttachmentFailure,
  locale : @i18n.Locale,
) -> String {
  match self {
    Cloud(failure) => failure.text(locale)
    Bridge(@interop.External(detail)) if detail.has_prefix("op ext:openseek/") =>
      generic_attachment_failure(locale)
    Bridge(problem) => problem.text(locale)
    Image(failure) => failure.text(locale)
    Refused(refusal) => attachment_refusal_text(refusal, locale)
    WorkspaceRequired =>
      match locale {
        English => "Choose a workspace before attaching files"
        SimplifiedChinese => "请先选择工作区，再添加文件附件"
        TraditionalChinese => "請先選擇工作區，再新增檔案附件"
        Japanese =>
          "ファイルを添付する前にワークスペースを選択してください"
        Spanish => "Elige un espacio de trabajo antes de adjuntar archivos"
      }
  }
}
