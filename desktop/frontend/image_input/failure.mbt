///|
#derive(Eq)
pub(all) enum Failure {
  ReadAttachmentsFailed(String)
  InvalidDocumentSize(String)
  Bridge(@interop.BridgeProblem)
}

///|
pub fn Failure::text(self : Failure, locale : @i18n.Locale) -> String {
  match (locale, self) {
    (_, Bridge(problem)) => problem.text(locale)
    (English, ReadAttachmentsFailed(detail)) =>
      "Could not read attachments: \{detail}"
    (SimplifiedChinese, ReadAttachmentsFailed(detail)) =>
      "无法读取附件：\{detail}"
    (TraditionalChinese, ReadAttachmentsFailed(detail)) =>
      "無法讀取附件：\{detail}"
    (Japanese, ReadAttachmentsFailed(detail)) =>
      "添付ファイルを読み取れません：\{detail}"
    (Spanish, ReadAttachmentsFailed(detail)) =>
      "No se pudieron leer los archivos adjuntos: \{detail}"
    (English, InvalidDocumentSize(name)) => "File must be 1 B–20 MiB: \{name}"
    (SimplifiedChinese, InvalidDocumentSize(name)) =>
      "文件需为 1 B–20 MiB：\{name}"
    (TraditionalChinese, InvalidDocumentSize(name)) =>
      "檔案需為 1 B–20 MiB：\{name}"
    (Japanese, InvalidDocumentSize(name)) =>
      "ファイルサイズは 1 B〜20 MiB：\{name}"
    (Spanish, InvalidDocumentSize(name)) =>
      "El archivo debe medir entre 1 B y 20 MiB: \{name}"
  }
}
