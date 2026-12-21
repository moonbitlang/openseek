// Unified entrypoints for synchronous (DOCX/XLSX/PPTX/MD/CSV/Code/Image) and
// asynchronous (PDF) partial excerpt extraction. All sync parsing is contained
// via `@js.Error_::wrap` so malformed/deeply-nested files can never crash the
// host update loop.

///|
const MaxBase64Chars : Int32 = 28 * 1024 * 1024

///|
// language = javascript
extern "js" fn js_decode_base64_or_empty(
  encoded : String,
  max_chars : Int32,
) -> Bytes =
  #|(encoded, maxChars) => {
  #|  if (typeof encoded !== "string" || encoded.length === 0 || encoded.length > maxChars) {
  #|    return new Uint8Array(0);
  #|  }
  #|  try {
  #|    const bin = atob(encoded);
  #|    const out = new Uint8Array(bin.length);
  #|    for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
  #|    return out;
  #|  } catch {
  #|    return new Uint8Array(0);
  #|  }
  #|}

///|
// language = javascript
extern "js" fn js_clean_base64_or_empty(
  encoded : String,
  max_chars : Int32,
) -> String =
  #|(encoded, maxChars) => {
  #|  if (typeof encoded !== "string" || encoded.length === 0 || encoded.length > maxChars) {
  #|    return "";
  #|  }
  #|  const cleaned = encoded.replace(/[ \t\r\n\f]+/g, "");
  #|  if (cleaned.length === 0 || cleaned.length % 4 !== 0 || !/^[A-Za-z0-9+/]+={0,2}$/.test(cleaned)) {
  #|    return "";
  #|  }
  #|  return cleaned;
  #|}

///|
fn decode_base64(encoded : String) -> Result[Bytes, String] {
  let bytes = js_decode_base64_or_empty(encoded, MaxBase64Chars)
  if bytes.is_empty() {
    Err("Invalid or oversized binary payload")
  } else {
    Ok(bytes)
  }
}

///|
fn is_binary_only_ext(ext : String) -> Bool {
  ext
  is ("pdf"
  | "docx"
  | "xlsx"
  | "pptx"
  | "png"
  | "jpg"
  | "jpeg"
  | "webp"
  | "gif")
}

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
fn extract_excerpt_sync_unchecked(
  payload : ExcerptPayload,
  excerpt : @workspace_file_ref.FileExcerptRef,
) -> Result[ExcerptContent?, String] {
  let ext = excerpt.file.extension.unwrap_or("").to_lower()
  match payload {
    TextPayload(text) => {
      guard !is_binary_only_ext(ext) else {
        return Err("Binary format requires binary content")
      }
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
        match decode_base64(data_base64) {
          Ok(bytes) => extract_docx(bytes, excerpt).map(c => Some(c))
          Err(err) => Err(err)
        }
      } else if ext == "xlsx" {
        match decode_base64(data_base64) {
          Ok(bytes) => extract_xlsx(bytes, excerpt).map(c => Some(c))
          Err(err) => Err(err)
        }
      } else if ext == "pptx" {
        match decode_base64(data_base64) {
          Ok(bytes) => extract_pptx(bytes, excerpt).map(c => Some(c))
          Err(err) => Err(err)
        }
      } else if allowed_image_mime(media_type, excerpt.file.extension)
        is Some(mime) {
        let cleaned = js_clean_base64_or_empty(data_base64, MaxBase64Chars)
        guard !cleaned.is_empty() else {
          return Err("Invalid image base64 payload")
        }
        Ok(
          Some({
            inner: Image(
              data_url="data:\{mime};base64,\{cleaned}",
              alt=excerpt.caption.unwrap_or(excerpt.file.name),
            ),
          }),
        )
      } else {
        Err("Unsupported binary file format for inline excerpt")
      }
  }
}

///|
/// Synchronously extract a bounded excerpt when the format does not require
/// async decoding. Returns `Ok(None)` for PDFs (which use `extract_excerpt_async`).
/// Contains any JS exception or parser stack overflow as `Err(...)`.
pub fn extract_excerpt_sync(
  payload : ExcerptPayload,
  excerpt : @workspace_file_ref.FileExcerptRef,
) -> Result[ExcerptContent?, String] {
  @js.Error_::wrap(() => {
    @js.Value::cast_from(extract_excerpt_sync_unchecked(payload, excerpt))
  }) catch {
    _ => Err("Failed to extract excerpt")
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
          match decode_base64(data_base64) {
            Ok(bytes) => extract_pdf_async(bytes, excerpt, pdfjs_url~)
            Err(err) => Err(err)
          }
        TextPayload(_) => Err("PDF requires binary content")
      }
  }
}
