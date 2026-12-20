// Unified entrypoints for synchronous (DOCX/XLSX/PPTX/MD/CSV/Code/Image) and
// asynchronous (PDF) partial excerpt extraction.

///|
// language = javascript
extern "js" fn js_decode_base64(encoded : String) -> Bytes =
  #|encoded => {
  #|  const bin = atob(encoded);
  #|  const out = new Uint8Array(bin.length);
  #|  for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
  #|  return out;
  #|}

///|
fn allowed_image_mime(media_type : String, ext : String?) -> String? {
  let base = media_type
    .split_once(";")
    .map(p => p.0)
    .unwrap_or(media_type)
    .trim()
    .to_owned()
    .to_lower()
  match base {
    "image/png" | "image/jpeg" | "image/webp" | "image/gif" => Some(base)
    "" | "application/octet-stream" =>
      match ext.unwrap_or("").to_lower() {
        "png" => Some("image/png")
        "jpg" | "jpeg" => Some("image/jpeg")
        "webp" => Some("image/webp")
        "gif" => Some("image/gif")
        _ => None
      }
    _ => None
  }
}

///|
/// Synchronously extract a bounded excerpt when the format does not require
/// async decoding. Returns `Ok(None)` for PDFs (which use `extract_excerpt_async`).
pub fn extract_excerpt_sync(
  payload : ExcerptPayload,
  excerpt : @workspace_file_ref.FileExcerptRef,
) -> Result[ExcerptContent?, String] {
  let ext = excerpt.file.extension.unwrap_or("").to_lower()
  match payload {
    TextPayload(text) => {
      let res = match ext {
        "md" | "markdown" | "mdx" => extract_markdown(text, excerpt)
        "csv" => extract_csv(text, excerpt, delimiter=',')
        "tsv" => extract_csv(text, excerpt, delimiter='\t')
        _ => extract_code(text, excerpt)
      }
      res.map(c => Some(c))
    }
    BinaryPayload(data_base64~, media_type~) =>
      if ext == "pdf" {
        Ok(None)
      } else if ext == "docx" {
        extract_docx(js_decode_base64(data_base64), excerpt).map(c => Some(c))
      } else if ext == "xlsx" {
        extract_xlsx(js_decode_base64(data_base64), excerpt).map(c => Some(c))
      } else if ext == "pptx" {
        extract_pptx(js_decode_base64(data_base64), excerpt).map(c => Some(c))
      } else if allowed_image_mime(media_type, excerpt.file.extension)
        is Some(mime) {
        Ok(
          Some(
            Image(
              data_url="data:\{mime};base64,\{data_base64}",
              alt=excerpt.caption.unwrap_or(excerpt.file.name),
            ),
          ),
        )
      } else {
        Err("Unsupported binary file format for inline excerpt")
      }
  }
}

///|
/// Full extraction entrypoint supporting both sync formats and async PDF pages.
pub async fn extract_excerpt_async(
  payload : ExcerptPayload,
  excerpt : @workspace_file_ref.FileExcerptRef,
  pdfjs_url~ : String = "/assets/vendor/pdfjs/build/pdf.js",
) -> Result[ExcerptContent, String] {
  match extract_excerpt_sync(payload, excerpt) {
    Ok(Some(content)) => Ok(content)
    Err(err) => Err(err)
    Ok(None) =>
      match payload {
        BinaryPayload(data_base64~, ..) =>
          extract_pdf_async(js_decode_base64(data_base64), excerpt, pdfjs_url~)
        TextPayload(_) => Err("PDF requires binary content")
      }
  }
}
