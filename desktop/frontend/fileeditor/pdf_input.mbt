///|
// The browser owns selection and composition. Keep the styled text in MoonBit
// so preview and commit always use the same snapshot, including empty spans.
priv struct PdfInput {
  mut line : @protocol.PdfEditableLine
  mut text : String
  mut segments : Array[@protocol.PdfEditSegment]
}

///|
fn PdfInput::new(line : @protocol.PdfEditableLine) -> PdfInput {
  {
    line,
    text: line.text,
    segments: [
      for span in line.spans => {
        { span_index: Some(span.span_index), text: span.text, }
      }
    ],
  }
}

///|
fn PdfInput::update(self : PdfInput, value : String, caret : Int32) -> Unit {
  let old = self.text
  if value == old {
    return
  }
  if value == self.line.text {
    self.segments = PdfInput::new(self.line).segments
    self.text = value
    return
  }
  // The caret disambiguates insertions in repeated text. UTF-16 offsets
  // from the DOM may share a surrogate between two different characters.
  let mut start = 0
  let mut end = old.length()
  let mut stop = value.length()
  while start < caret &&
        start < stop &&
        start < end &&
        old[start] == value[start] {
    start += 1
  }
  if start > 0 && old[start - 1].is_leading_surrogate() {
    start -= 1
  }
  while end > start && stop > start && old[end - 1] == value[stop - 1] {
    end -= 1
    stop -= 1
  }
  if end < old.length() && old[end].is_trailing_surrogate() {
    end += 1
    stop += 1
  }
  let inserted = value[start:stop]
  let mut offset = 0
  let mut placed = false
  let next = self.segments.copy()
  for i, segment in self.segments {
    let text = segment.text
    let limit = offset + text.length()
    if start <= limit && end >= offset {
      let here = !placed &&
        (start < limit || start == end || i == next.length() - 1)
      let buf = StringBuilder()
      buf.write_view(text[:(start - offset).max(0)])
      if here {
        buf.write_view(inserted)
        placed = true
      }
      buf.write_view(text[(end - offset).min(text.length()):])
      next[i] = { ..segment, text: buf.to_string(), }
    }
    offset = limit
  }
  self.text = value
  self.segments = next
}

///|
fn PdfInput::edit(
  self : PdfInput,
  path : String,
  sig : String,
) -> @protocol.EditPdfTextPayload {
  let line = self.line
  {
    path,
    expected_sig: sig,
    page: line.page,
    line_id: line.line_id,
    line_ids: line.line_ids,
    expected_text: line.text,
    expected_line_texts: line.expected_line_texts,
    replacement_text: self.text,
    segments: self.segments,
    wrap_width_user: if line.is_multiline_paragraph {
      Some(line.wrap_width_user)
    } else {
      None
    },
    line_leading_user: if line.is_multiline_paragraph {
      Some(line.line_leading_user)
    } else {
      None
    },
  }
}

///|
// A rewrite may change operator IDs. Use the same unique target for the
// focused editor and for edits already waiting in the write queue.
fn pdf_match_line(
  old : @protocol.PdfEditableLine,
  lines : Array[@protocol.PdfEditableLine],
) -> Int32? {
  let mut found = None
  for i, line in lines {
    if line.editable &&
      line.page == old.page &&
      line.text == old.text &&
      line.baseline_x == old.baseline_x &&
      line.baseline_y == old.baseline_y &&
      line.spans == old.spans {
      if found is Some(_) {
        return None
      }
      found = Some(i)
    }
  }
  found
}

///|
// A soft wrap may insert or remove spaces. Translate the PDF caret offsets
// back to UTF-16 positions in the actual textarea value.
fn pdf_caret_offsets(
  text : String,
  spans : Array[@protocol.PdfEditableSpan],
) -> Array[Array[(Int32, Double)]] {
  let mut offset = 0
  let result = []
  for span in spans {
    let offsets = [offset]
    for c in span.text {
      if !c.is_whitespace() {
        while text.get_char(offset) is Some(space) && space.is_whitespace() {
          offset += space.utf16_len()
        }
        offsets[offsets.length() - 1] = offset
      }
      if text.get_char(offset) == Some(c) {
        offset += c.utf16_len()
      }
      if c.utf16_len() == 2 {
        offsets.push(offset)
      }
      offsets.push(offset)
    }
    result.push(
      [
        for (i, x) in span.carets if i >= 0 && i < offsets.length() => {
          (offsets[i], x)
        }
      ],
    )
  }
  result
}

///|
fn pdf_caret_layout(line : @protocol.PdfEditableLine, text : String) -> Json {
  let offsets = pdf_caret_offsets(text, line.spans)
  let spans : Array[Json] = [
    for i, span in line.spans => {
      {
        "line_index": Json(span.line_index),
        "min_y": Json(span.min_y),
        "max_y": Json(span.max_y),
        "carets": Json(offsets[i]),
      }
    }
  ]
  {
    "trimmed_min_x": Json(line.trimmed_min_x),
    "trimmed_min_y": Json(line.trimmed_min_y),
    "trimmed_max_x": Json(line.trimmed_max_x),
    "trimmed_max_y": Json(line.trimmed_max_y),
    "spans": Json::array(spans),
  }
}
