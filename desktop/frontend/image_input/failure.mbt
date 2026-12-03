///|
#derive(Eq)
pub(all) enum Failure {
  ReadAttachmentsFailed(String)
  InvalidDocumentSize(String)
  ImagesUnsupported
  ImageTooLarge(String)
  EmptyImage(String)
  UnsupportedFormat(String)
  Bridge(@interop.BridgeProblem)
}

///|
pub extend Failure with Eq::{equal, not_equal}

///|
pub fn Failure::text(self : Failure, locale : @i18n.Locale) -> String {
  let max_image_mib = @protocol.MaxImageBytes / 1024 / 1024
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
    (English, InvalidDocumentSize(name)) =>
      "Document must be 1 B–20 MiB: \{name}"
    (SimplifiedChinese, InvalidDocumentSize(name)) =>
      "文档需为 1 B–20 MiB：\{name}"
    (TraditionalChinese, InvalidDocumentSize(name)) =>
      "文件需為 1 B–20 MiB：\{name}"
    (Japanese, InvalidDocumentSize(name)) =>
      "文書サイズは 1 B〜20 MiB：\{name}"
    (Spanish, InvalidDocumentSize(name)) =>
      "El documento debe medir entre 1 B y 20 MiB: \{name}"
    (English, ImagesUnsupported) =>
      "Images unsupported. Use PDF, DOCX, XLSX, or PPTX."
    (SimplifiedChinese, ImagesUnsupported) =>
      "当前模型不支持图片，请用 PDF、DOCX、XLSX 或 PPTX。"
    (TraditionalChinese, ImagesUnsupported) =>
      "目前模型不支援圖片，請用 PDF、DOCX、XLSX 或 PPTX。"
    (Japanese, ImagesUnsupported) =>
      "画像非対応です。PDF、DOCX、XLSX、PPTX を選択してください。"
    (Spanish, ImagesUnsupported) =>
      "Imágenes no admitidas. Usa PDF, DOCX, XLSX o PPTX."
    (English, ImageTooLarge(name)) =>
      "Image exceeds \{max_image_mib} MiB: \{name}"
    (SimplifiedChinese, ImageTooLarge(name)) =>
      "图片超过 \{max_image_mib} MiB：\{name}"
    (TraditionalChinese, ImageTooLarge(name)) =>
      "圖片超過 \{max_image_mib} MiB：\{name}"
    (Japanese, ImageTooLarge(name)) =>
      "画像が \{max_image_mib} MiB を超えています：\{name}"
    (Spanish, ImageTooLarge(name)) =>
      "Imagen superior a \{max_image_mib} MiB: \{name}"
    (English, EmptyImage(name)) => "Image is empty: \{name}"
    (SimplifiedChinese, EmptyImage(name)) => "图片为空：\{name}"
    (TraditionalChinese, EmptyImage(name)) => "圖片為空：\{name}"
    (Japanese, EmptyImage(name)) => "画像が空です：\{name}"
    (Spanish, EmptyImage(name)) => "La imagen está vacía: \{name}"
    (English, UnsupportedFormat(name)) =>
      "Unsupported format (use PNG, JPEG, WebP, GIF, PDF, DOCX, XLSX, PPTX): \{name}"
    (SimplifiedChinese, UnsupportedFormat(name)) =>
      "仅支持 PNG、JPEG、WebP、GIF、PDF、DOCX、XLSX、PPTX：\{name}"
    (TraditionalChinese, UnsupportedFormat(name)) =>
      "僅支援 PNG、JPEG、WebP、GIF、PDF、DOCX、XLSX、PPTX：\{name}"
    (Japanese, UnsupportedFormat(name)) =>
      "対応形式は PNG、JPEG、WebP、GIF、PDF、DOCX、XLSX、PPTX です：\{name}"
    (Spanish, UnsupportedFormat(name)) =>
      "Formato no admitido (usa PNG, JPEG, WebP, GIF, PDF, DOCX, XLSX o PPTX): \{name}"
  }
}
