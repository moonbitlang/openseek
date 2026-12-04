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
      "This model does not support images. Choose PDF, DOCX, XLSX, PPTX or Markdown documents."
    (SimplifiedChinese, ImagesUnsupported) =>
      "当前模型不支持图片，请选择 PDF、DOCX、XLSX、PPTX 或 Markdown 文档。"
    (TraditionalChinese, ImagesUnsupported) =>
      "目前模型不支援圖片，請選擇 PDF、DOCX、XLSX、PPTX 或 Markdown 文件。"
    (Japanese, ImagesUnsupported) =>
      "このモデルは画像をサポートしていません。PDF、DOCX、XLSX、PPTX、Markdown の文書を選択してください。"
    (Spanish, ImagesUnsupported) =>
      "Este modelo no admite imágenes. Elige documentos PDF, DOCX, XLSX, PPTX o Markdown."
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
      "Choose PNG, JPEG, WebP or GIF images, or PDF, DOCX, XLSX, PPTX or Markdown documents: \{name}"
    (SimplifiedChinese, UnsupportedFormat(name)) =>
      "请选择 PNG、JPEG、WebP、GIF 图片或 PDF、DOCX、XLSX、PPTX、Markdown 文档：\{name}"
    (TraditionalChinese, UnsupportedFormat(name)) =>
      "請選擇 PNG、JPEG、WebP、GIF 圖片或 PDF、DOCX、XLSX、PPTX、Markdown 文件：\{name}"
    (Japanese, UnsupportedFormat(name)) =>
      "PNG、JPEG、WebP、GIF の画像、または PDF、DOCX、XLSX、PPTX、Markdown の文書を選択してください：\{name}"
    (Spanish, UnsupportedFormat(name)) =>
      "Elige imágenes PNG, JPEG, WebP o GIF, o documentos PDF, DOCX, XLSX, PPTX o Markdown: \{name}"
  }
}
