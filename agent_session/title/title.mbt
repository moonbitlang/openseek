///|
fn strip_leading_pdf_manual_edits(text : String) -> String {
  let trimmed = text.trim_start()
  if trimmed.has_prefix("<pdf_manual_edits>\n") &&
    trimmed.split_once("\n</pdf_manual_edits>") is Some((_, after)) {
    after.trim_start().to_owned()
  } else if trimmed.has_prefix("<pdf_manual_edits>\r\n") &&
    trimmed.split_once("\r\n</pdf_manual_edits>") is Some((_, after)) {
    after.trim_start().to_owned()
  } else {
    text
  }
}

///|
/// The default session title for the text and image presence of the first user message.
pub fn from_prompt(first_prompt : String, has_image~ : Bool = false) -> String {
  let first_prompt = strip_leading_pdf_manual_edits(first_prompt)
  let first_prompt = preview_text(first_prompt, has_image~)
  let first_prompt = match @command_context.parse(first_prompt) {
    Some(shell) => "$ \{shell.command}"
    None => first_prompt
  }
  let content = first_prompt.trim()
  match content.split_once("\n") {
    Some((line, _)) => line.trim().to_owned()
    None => content.to_owned()
  }
}

///|
/// Text used for the first prompt preview, including image-only messages.
pub fn preview_text(text : String, has_image~ : Bool) -> String {
  if has_image && text.is_blank() {
    "[Image]"
  } else {
    text
  }
}
