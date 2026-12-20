// Unified format dispatcher for synchronous (DOCX, XLSX, PPTX, Markdown, CSV,
// Code/Text, Raster Images) and asynchronous (PDF single-page) excerpt extraction.

///|
fn is_safe_raster_media_type(media_type : String) -> Bool {
  let lower = ascii_lower(media_type.trim().to_owned())
  lower is ("image/png" | "image/jpeg" | "image/webp" | "image/gif")
}

///|
/// Extract an inline excerpt synchronously for all non-PDF formats.
/// Returns `Ok(None)` when the payload is a PDF that requires `extract_pdf_async`.
pub fn extract_excerpt_sync(
  payload : ExcerptPayload,
  excerpt : @workspace_file_ref.FileExcerptRef,
) -> Result[ExcerptContent?, String] {
  let ext = excerpt.file.extension.unwrap_or("")
  match payload {
    TextPayload(text) =>
      match ext {
        "md" | "markdown" =>
          extract_markdown(text, excerpt).map(content => Some(content))
        "csv" =>
          extract_csv(text, excerpt, delimiter=',').map(content => Some(content))
        "tsv" =>
          extract_csv(text, excerpt, delimiter='\t').map(content => {
            Some(content)
          })
        _ => extract_code(text, excerpt).map(content => Some(content))
      }
    BinaryPayload(data_base64~, media_type~) => {
      if is_safe_raster_media_type(media_type) {
        return Ok(
          Some(
            Image(
              data_url="data:\{media_type};base64,\{data_base64}",
              alt=excerpt.caption.unwrap_or(excerpt.file.name),
            ),
          ),
        )
      }
      if ext == "pdf" || ascii_lower(media_type) == "application/pdf" {
        return Ok(None)
      }
      let bytes = @base64.decode(data_base64) catch {
        _ => return Err("Invalid base64 document payload")
      }
      match ext {
        "docx" => extract_docx(bytes, excerpt).map(content => Some(content))
        "xlsx" => extract_xlsx(bytes, excerpt).map(content => Some(content))
        "pptx" => extract_pptx(bytes, excerpt).map(content => Some(content))
        _ => Err("Unsupported binary file format for inline excerpt")
      }
    }
  }
}

///|
/// Extract an inline excerpt for any supported format, including single-page
/// on-demand PDF text extraction.
pub async fn extract_excerpt_async(
  payload : ExcerptPayload,
  excerpt : @workspace_file_ref.FileExcerptRef,
  pdfjs_url~ : String = "/assets/vendor/pdfjs/build/pdf.js",
) -> Result[ExcerptContent, String] {
  match extract_excerpt_sync(payload, excerpt) {
    Ok(Some(content)) => Ok(content)
    Err(msg) => Err(msg)
    Ok(None) =>
      match payload {
        BinaryPayload(data_base64~, ..) => {
          let bytes = @base64.decode(data_base64) catch {
            _ => return Err("Invalid base64 PDF payload")
          }
          extract_pdf_async(bytes, excerpt, pdfjs_url~)
        }
        TextPayload(_) => Err("Unexpected text payload for PDF")
      }
  }
}
