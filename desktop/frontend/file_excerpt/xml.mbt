// Bounded targeted ZIP entry extraction (using `moonbitlang/core/archive/zip`
// `DirectoryReader` so only requested XML parts are decompressed) and a safe,
// non-recursive OOXML XML parser with zero entity-expansion attacks.

///|
const MaxZipDirectoryBytes : UInt64 = 2UL * 1024UL * 1024UL

///|
const MaxZipEntries : UInt64 = 8192UL

///|
const MaxZipEntryOutputBytes : UInt64 = 8UL * 1024UL * 1024UL

///|
const MaxXmlDepth : Int32 = 128

///|
const MaxXmlNodes : Int32 = 250_000

///|
priv struct ZipHandle {
  bytes : Bytes
  directory : @zip.Directory
}

///|
fn open_zip_directory(bytes : Bytes) -> Result[ZipHandle, String] {
  let total_len = bytes.length().to_uint64()
  let reader = @zip.DirectoryReader(
    total_len,
    limits=@zip.DirectoryLimits(
      max_directory_bytes=MaxZipDirectoryBytes,
      max_entries=MaxZipEntries,
    ),
  )
  let mut chunk : BytesView = bytes[0:0]
  for ;; {
    let step = reader.advance(chunk) catch {
      err => return Err("Failed to read archive directory: \{err}")
    }
    match step {
      Done(directory) => return Ok({ bytes, directory, })
      NeedRead(range) => {
        let offset = range.offset().to_int()
        let len = range.length()
        if offset < 0 || len < 0 || offset + len > bytes.length() {
          return Err("Archive directory range out of bounds")
        }
        chunk = bytes[offset:offset + len]
      }
    }
  }
}

///|
fn normalize_zip_path(path : String) -> String {
  let replaced = path.replace_all(old="\\", new="/")
  let trimmed = match replaced.strip_prefix("/") {
    Some(rest) => rest.to_owned()
    None => replaced
  }
  let segments : Array[String] = []
  for part in trimmed.split("/") {
    let seg = part.to_owned()
    if seg.is_empty() || seg == "." {
      continue
    }
    if seg == ".." {
      if !segments.is_empty() {
        ignore(segments.pop())
      }
      continue
    }
    segments.push(seg)
  }
  segments.join("/")
}

///|
fn resolve_opc_target(base_dir : String, target : String) -> String {
  let replaced = target.replace_all(old="\\", new="/")
  if replaced.has_prefix("/") {
    normalize_zip_path(replaced)
  } else if base_dir.is_empty() {
    normalize_zip_path(replaced)
  } else {
    normalize_zip_path("\{base_dir}/\{replaced}")
  }
}

///|
fn ZipHandle::read_entry_text(
  self : ZipHandle,
  target_path : String,
) -> Result[String?, String] {
  let want = ascii_lower(normalize_zip_path(target_path))
  let entries = self.directory.entries()
  let mut found_index : Int32? = None
  for index, entry in entries {
    if ascii_lower(normalize_zip_path(entry.name())) == want {
      found_index = Some(index)
      break
    }
  }
  guard found_index is Some(index) else { return Ok(None) }
  let entry = entries[index]
  if entry.is_directory() {
    return Ok(None)
  }
  if entry.is_encrypted() {
    return Err("Encrypted OOXML entry")
  }
  let reader = self.directory.open_entry(
    index,
    limits=@zip.EntryReadLimits(max_output_bytes=MaxZipEntryOutputBytes),
  ) catch {
    err => return Err("Failed to open archive entry: \{err}")
  }
  let out : Array[Byte] = []
  let scratch : FixedArray[Byte] = FixedArray::make(32768, b'\x00')
  let mut chunk : BytesView = self.bytes[0:0]
  for ;; {
    let step = reader.step(chunk, scratch.mut_view()) catch {
      err => return Err("Failed to decompress archive entry: \{err}")
    }
    let produced = reader.last_produced()
    for i in 0..<produced {
      out.push(scratch[i])
    }
    match step {
      Done => break
      NeedMoreOutput => chunk = self.bytes[0:0]
      NeedRead(range) => {
        let offset = range.offset().to_int()
        let len = range.length()
        if offset < 0 || len < 0 || offset + len > self.bytes.length() {
          return Err("Archive entry range out of bounds")
        }
        chunk = self.bytes[offset:offset + len]
      }
    }
  }
  let decoded = @utf8.decode_lossy(Bytes::from_array(out)[:])
  Ok(Some(decoded))
}

///|
priv enum XmlNode {
  Element(XmlElement)
  Text(String)
}

///|
priv struct XmlElement {
  name : String
  attrs : Map[String, String]
  children : Array[XmlNode]
}

///|
fn xml_local_name(name : String) -> String {
  match name.split_once(":") {
    Some((_, local_part)) => local_part.to_owned()
    None => name
  }
}

///|
fn XmlElement::local_name(self : XmlElement) -> String {
  xml_local_name(self.name)
}

///|
fn XmlElement::attr(self : XmlElement, local_key : String) -> String? {
  if self.attrs.get(local_key) is Some(value) {
    return Some(value)
  }
  for key, value in self.attrs {
    if xml_local_name(key) == local_key {
      return Some(value)
    }
  }
  None
}

///|
fn XmlElement::child(self : XmlElement, local_tag : String) -> XmlElement? {
  for node in self.children {
    if node is Element(el) && el.local_name() == local_tag {
      return Some(el)
    }
  }
  None
}

///|
fn XmlElement::children_named(
  self : XmlElement,
  local_tag : String,
) -> Array[XmlElement] {
  let out : Array[XmlElement] = []
  for node in self.children {
    if node is Element(el) && el.local_name() == local_tag {
      out.push(el)
    }
  }
  out
}

///|
fn XmlElement::text_content(self : XmlElement) -> String {
  let out = StringBuilder()
  let stack : Array[XmlNode] = []
  for i = self.children.length() - 1; i >= 0; i = i - 1 {
    stack.push(self.children[i])
  }
  while !stack.is_empty() {
    match stack.pop() {
      Some(Text(t)) => out.write_string(t)
      Some(Element(el)) =>
        for i = el.children.length() - 1; i >= 0; i = i - 1 {
          stack.push(el.children[i])
        }
      None => break
    }
  }
  out.to_string()
}

///|
fn decode_xml_entities(raw : String) -> String {
  if !raw.contains("&") {
    return raw
  }
  let out = StringBuilder()
  let len = raw.length()
  let mut i = 0
  while i < len {
    if raw.code_unit_at(i) == '&' {
      let mut semi = -1
      let limit = if i + 16 < len { i + 16 } else { len }
      for j in (i + 1)..<limit {
        if raw.code_unit_at(j) == ';' {
          semi = j
          break
        }
      }
      if semi > i + 1 {
        let entity = raw.exact_view(start=i + 1, end=semi).to_owned()
        match entity {
          "amp" => {
            out.write_char('&')
            i = semi + 1
            continue
          }
          "lt" => {
            out.write_char('<')
            i = semi + 1
            continue
          }
          "gt" => {
            out.write_char('>')
            i = semi + 1
            continue
          }
          "quot" => {
            out.write_char('"')
            i = semi + 1
            continue
          }
          "apos" => {
            out.write_char('\'')
            i = semi + 1
            continue
          }
          _ if entity.has_prefix("#x") || entity.has_prefix("#X") => {
            let hex = entity.exact_view(start=2)
            let code = @string.parse_int(hex, radix=16) catch { _ => -1 }
            if code >= 1 &&
              code <= 0x10FFFF &&
              !(code >= 0xD800 && code <= 0xDFFF) {
              out.write_char(code.unsafe_to_char())
              i = semi + 1
              continue
            }
          }
          _ if entity.has_prefix("#") => {
            let dec = entity.exact_view(start=1)
            let code = @string.parse_int(dec, radix=10) catch { _ => -1 }
            if code >= 1 &&
              code <= 0x10FFFF &&
              !(code >= 0xD800 && code <= 0xDFFF) {
              out.write_char(code.unsafe_to_char())
              i = semi + 1
              continue
            }
          }
          _ => ()
        }
      }
    }
    let unit = raw.code_unit_at(i).to_int()
    if unit >= 0xD800 && unit <= 0xDBFF && i + 1 < len {
      let low = raw.code_unit_at(i + 1).to_int()
      if low >= 0xDC00 && low <= 0xDFFF {
        let scalar = 0x10000 + ((unit - 0xD800) << 10) + (low - 0xDC00)
        out.write_char(scalar.unsafe_to_char())
        i += 2
        continue
      }
    }
    if !(unit >= 0xD800 && unit <= 0xDFFF) {
      out.write_char(unit.unsafe_to_char())
    }
    i += 1
  }
  out.to_string()
}

///|
fn is_xml_ws(unit : UInt16) -> Bool {
  unit == ' ' || unit == '\t' || unit == '\r' || unit == '\n'
}

///|
fn is_xml_name_end(unit : UInt16) -> Bool {
  is_xml_ws(unit) || unit == '/' || unit == '>' || unit == '='
}

///|
fn parse_xml(source : String) -> XmlElement? {
  let len = source.length()
  let mut i = 0
  // Skip UTF-8 BOM if present.
  if len > 0 && source.code_unit_at(0) == 0xFEFF {
    i = 1
  }
  let root : XmlElement = { name: "#root", attrs: Map([]), children: [], }
  let stack : Array[XmlElement] = [root]
  let mut node_count = 0
  while i < len {
    if node_count >= MaxXmlNodes {
      break
    }
    if source.code_unit_at(i) == '<' {
      // Comment <!-- ... -->
      if i + 4 <= len && source.exact_view(start=i, end=i + 4) == "<!--" {
        match source.exact_view(start=i + 4).find("-->") {
          Some(off) => i = i + 4 + off + 3
          None => break
        }
        continue
      }
      // CDATA <![CDATA[ ... ]]>
      if i + 9 <= len && source.exact_view(start=i, end=i + 9) == "<![CDATA[" {
        match source.exact_view(start=i + 9).find("]]>") {
          Some(off) => {
            let text = source
              .exact_view(start=i + 9, end=i + 9 + off)
              .to_owned()
            if !text.is_empty() && stack.length() > 1 {
              stack[stack.length() - 1].children.push(Text(text))
              node_count += 1
            }
            i = i + 9 + off + 3
          }
          None => break
        }
        continue
      }
      // Processing instruction <? ... ?>
      if i + 2 <= len && source.code_unit_at(i + 1) == '?' {
        match source.exact_view(start=i + 2).find("?>") {
          Some(off) => i = i + 2 + off + 2
          None => break
        }
        continue
      }
      // DOCTYPE / declaration <! ... > (never expands entities!)
      if i + 2 <= len && source.code_unit_at(i + 1) == '!' {
        let mut depth = 1
        let mut j = i + 2
        let mut in_quote : UInt16 = 0
        while j < len && depth > 0 {
          let u = source.code_unit_at(j)
          if in_quote != 0 {
            if u == in_quote {
              in_quote = 0
            }
          } else if u == '"' || u == '\'' {
            in_quote = u
          } else if u == '<' {
            depth += 1
          } else if u == '>' {
            depth -= 1
          }
          j += 1
        }
        i = j
        continue
      }
      // Closing tag </name>
      if i + 2 <= len && source.code_unit_at(i + 1) == '/' {
        let mut j = i + 2
        while j < len && is_xml_ws(source.code_unit_at(j)) {
          j += 1
        }
        let name_start = j
        while j < len && !is_xml_name_end(source.code_unit_at(j)) {
          j += 1
        }
        let close_name = source.exact_view(start=name_start, end=j).to_owned()
        while j < len && source.code_unit_at(j) != '>' {
          j += 1
        }
        i = if j < len { j + 1 } else { len }
        // Pop matching element from stack (tolerating minor mismatches).
        if stack.length() > 1 {
          if stack[stack.length() - 1].name == close_name {
            ignore(stack.pop())
          } else {
            let mut match_idx = -1
            for k = stack.length() - 1; k >= 1; k = k - 1 {
              if stack[k].name == close_name {
                match_idx = k
                break
              }
            }
            if match_idx >= 1 {
              while stack.length() > match_idx {
                ignore(stack.pop())
              }
            }
          }
        }
        continue
      }
      // Opening / self-closing tag <name attr="val" ...>
      let mut j = i + 1
      while j < len && is_xml_ws(source.code_unit_at(j)) {
        j += 1
      }
      let name_start = j
      while j < len && !is_xml_name_end(source.code_unit_at(j)) {
        j += 1
      }
      let tag_name = source.exact_view(start=name_start, end=j).to_owned()
      if tag_name.is_empty() {
        i += 1
        continue
      }
      let attrs : Map[String, String] = Map([])
      let mut self_closing = false
      while j < len {
        while j < len && is_xml_ws(source.code_unit_at(j)) {
          j += 1
        }
        if j >= len {
          break
        }
        let u = source.code_unit_at(j)
        if u == '>' {
          j += 1
          break
        }
        if u == '/' && j + 1 < len && source.code_unit_at(j + 1) == '>' {
          self_closing = true
          j += 2
          break
        }
        let attr_start = j
        while j < len && !is_xml_name_end(source.code_unit_at(j)) {
          j += 1
        }
        let attr_name = source.exact_view(start=attr_start, end=j).to_owned()
        while j < len && is_xml_ws(source.code_unit_at(j)) {
          j += 1
        }
        if j < len && source.code_unit_at(j) == '=' {
          j += 1
          while j < len && is_xml_ws(source.code_unit_at(j)) {
            j += 1
          }
          if j < len &&
            (source.code_unit_at(j) == '"' || source.code_unit_at(j) == '\'') {
            let quote = source.code_unit_at(j)
            j += 1
            let val_start = j
            while j < len && source.code_unit_at(j) != quote {
              j += 1
            }
            let raw_val = source.exact_view(start=val_start, end=j).to_owned()
            if !attr_name.is_empty() {
              attrs[attr_name] = decode_xml_entities(raw_val)
            }
            if j < len {
              j += 1
            }
          }
        } else if attr_name.is_empty() {
          j += 1
        }
      }
      i = j
      let element : XmlElement = { name: tag_name, attrs, children: [], }
      if stack.length() <= MaxXmlDepth {
        stack[stack.length() - 1].children.push(Element(element))
        node_count += 1
        if !self_closing {
          stack.push(element)
        }
      }
    } else {
      let text_start = i
      while i < len && source.code_unit_at(i) != '<' {
        i += 1
      }
      if stack.length() > 1 {
        let raw_text = source.exact_view(start=text_start, end=i).to_owned()
        let decoded = decode_xml_entities(raw_text)
        if !decoded.is_empty() {
          stack[stack.length() - 1].children.push(Text(decoded))
          node_count += 1
        }
      }
    }
  }
  for child in root.children {
    if child is Element(el) {
      return Some(el)
    }
  }
  None
}

///|
/// Parse an OOXML `.rels` XML into a map of `Id -> Target`.
fn parse_rels_map(xml : String) -> Map[String, String] {
  let rels : Map[String, String] = Map([])
  guard parse_xml(xml) is Some(root) else { return rels }
  for rel in root.children_named("Relationship") {
    if rel.attr("Id") is Some(id) && rel.attr("Target") is Some(target) {
      rels[id] = target
    }
  }
  rels
}
