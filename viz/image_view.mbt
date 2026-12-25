// ---- images in the transcript ----------------------------------------------

///|
/// What the viewer knows about an image it draws: where to load it from, and
/// the facts its caption states.
priv struct ImageFacts {
  src : String
  media_type : String
  byte_count : Int32
  /// Width and height in pixels, read from the image's header; `None` when
  /// the header could not be read.
  size : (Int32, Int32)?
}

///|
/// Facts for a durable image. The data URL is built once per image (see
/// `cached_image_src`): the viewer redraws the whole log on every update.
fn durable_image_facts(image : @agent_session.Image) -> ImageFacts {
  {
    src: cached_image_src(image.bytes, () => image.data_url()),
    media_type: image.media_type,
    byte_count: image.bytes.length(),
    size: image_pixel_size(image.bytes),
  }
}

///|
/// Facts for an image the model view holds only as a `data:` URL. The byte
/// count comes from the base64 length and the pixel size from a decoded
/// prefix, so the whole image is never decoded just for its caption.
fn data_url_image_facts(url : String) -> ImageFacts? {
  guard url is [.. "data:", .. rest] && rest.find(";base64,") is Some(split) else {
    return None
  }
  let media_type = rest[:split].to_owned()
  let data = rest[split + ";base64,".length():]
  let padding = if data is [.., '=', '='] {
    2
  } else if data is [.., '='] {
    1
  } else {
    0
  }
  let head_length = if data.length() / 4 * 4 < 65536 {
    data.length() / 4 * 4
  } else {
    65536
  }
  let head = Some(@base64.decode(data[:head_length])) catch { _ => None }
  Some({
    src: url,
    media_type,
    byte_count: data.length() / 4 * 3 - padding,
    size: head.bind(image_pixel_size),
  })
}

///|
/// The data URL for `bytes`, computed by `encode` the first time and reused
/// while the same decoded image stays loaded.
// language = javascript
extern "js" fn cached_image_src(bytes : Bytes, encode : () -> String) -> String =
  #|(bytes, encode) => {
  #|  if (typeof bytes !== "object" || bytes === null) return encode();
  #|  const cache = (globalThis.__openseekImageSrc ??= new WeakMap());
  #|  let src = cache.get(bytes);
  #|  if (src === undefined) {
  #|    src = encode();
  #|    cache.set(bytes, src);
  #|  }
  #|  return src;
  #|}

///|
/// An image drawn as a thumbnail that opens to full size on click, with a
/// caption: the file it was read from (when known), its pixel size, format
/// and byte size.
fn image_figure(facts : ImageFacts, path : String?) -> @html.Html {
  let name = path.map(basename)
  let format = image_format_label(facts.media_type)
  let details : Array[String] = [
    ..if facts.size is Some((width, height)) {
      ["\{width}×\{height}"]
    },
    format,
    byte_size_label(facts.byte_count),
  ]
  let alt = match name {
    Some(name) => "Image \{name}"
    None => "Image (\{format})"
  }
  @html.figure(class="image-result") <| [
    @html.details(class="image-zoom") <| [
      @html.summary(
        title="Click to zoom in or out",
        attrs=@html.Attrs::build().aria_label(
          "Zoom \{name.unwrap_or("image (\{format})")}",
        ),
      ) <| [
        @html.img(
          class="image-thumb",
          src=facts.src,
          alt~,
          decoding="async",
          loading="lazy",
        ),
      ],
    ],
    @html.figcaption(class="image-caption") <| [
      ..if name is Some(name) {
        [@html.span(class="image-name", title=path.unwrap_or(name)) <| name]
      },
      @html.span(class="image-details") <| details.join(" · "),
    ],
  ]
}

///|
/// What the `image` tool says ahead of the image it read:
/// `Image: /abs/path.png` then `image/png, 42260 bytes`.
priv struct ImageToolHeader {
  path : String
  media_type : String
  byte_count : Int32
}

///|
/// Whether this header describes an image of `media_type` and `byte_count`
/// bytes, so text that only looks like it never captions another image.
fn ImageToolHeader::describes(
  self : ImageToolHeader,
  media_type : String,
  byte_count : Int32,
) -> Bool {
  self.media_type == media_type && self.byte_count == byte_count
}

///|
/// The `image` tool's header, or `None` for any other text.
fn image_tool_header(text : String) -> ImageToolHeader? {
  guard text.has_prefix("Image: ") else { return None }
  let lines : Array[StringView] = text
    .trim_end(chars="\n")
    .split("\n")
    .collect()
  guard lines is [[.. "Image: ", .. path], [.. head, .. " bytes"]] &&
    !path.is_blank() &&
    head.rev_find(", ") is Some(comma) &&
    head[comma + 2:] is count &&
    count.length() is (1..<=9) &&
    count.iter().all(c => c is ('0'..<='9')) else {
    return None
  }
  let byte_count = count
    .iter()
    .fold(init=0, (n, c) => n * 10 + (c.to_int() - '0'.to_int()))
  Some({
    path: path.to_owned(),
    media_type: head[:comma].to_owned(),
    byte_count,
  })
}

///|
fn basename(path : String) -> String {
  let slash = path.rev_find("/").unwrap_or(-1)
  let backslash = path.rev_find("\\").unwrap_or(-1)
  let last = if slash > backslash { slash } else { backslash }
  match (if last >= 0 { Some(last) } else { None }) {
    Some(index) if index + 1 < path.length() => path[index + 1:].to_owned()
    _ => path
  }
}

///|
/// `PNG` for `image/png`; any other media type is shown as it is.
fn image_format_label(media_type : String) -> String {
  match media_type {
    "image/png" => "PNG"
    "image/jpeg" => "JPEG"
    "image/gif" => "GIF"
    "image/webp" => "WebP"
    other => other
  }
}

///|
/// `812 B`, `41.3 KiB`, `2.0 MiB`.
fn byte_size_label(bytes : Int32) -> String {
  fn tenths(value : Int64, unit : Int64) -> String {
    let tenths = (value * 10 + unit / 2) / unit
    "\{tenths / 10}.\{tenths % 10}"
  }

  let value = bytes.to_int64()
  if value < 1024 {
    "\{value} B"
  } else if value < 1024 * 1024 {
    "\{tenths(value, 1024)} KiB"
  } else {
    "\{tenths(value, 1024 * 1024)} MiB"
  }
}

///|
/// Width and height from a PNG, GIF, JPEG or WebP header, or `None` when the
/// header is not one of those or is cut short.
fn image_pixel_size(bytes : Bytes) -> (Int32, Int32)? {
  let length = bytes.length()
  fn at(index : Int32) -> Int32 {
    bytes[index].to_int()
  }

  fn be16(index : Int32) -> Int32 {
    (at(index) << 8) | at(index + 1)
  }

  fn le16(index : Int32) -> Int32 {
    at(index) | (at(index + 1) << 8)
  }

  fn le24(index : Int32) -> Int32 {
    at(index) | (at(index + 1) << 8) | (at(index + 2) << 16)
  }

  fn is_ascii(index : Int32, tag : String) -> Bool {
    guard index + tag.length() <= length else { return false }
    let mut offset = 0
    for char in tag {
      if at(index + offset) != char.to_int() {
        return false
      }
      offset += 1
    }
    true
  }

  let size = if length >= 24 && at(0) == 0x89 && is_ascii(1, "PNG") {
    let width = (be16(16) << 16) | be16(18)
    let height = (be16(20) << 16) | be16(22)
    Some((width, height))
  } else if length >= 10 && is_ascii(0, "GIF8") {
    Some((le16(6), le16(8)))
  } else if length >= 30 && is_ascii(0, "RIFF") && is_ascii(8, "WEBP") {
    if is_ascii(12, "VP8 ") {
      Some((le16(26) & 0x3fff, le16(28) & 0x3fff))
    } else if is_ascii(12, "VP8L") {
      let bits = le16(21) | (le16(23) << 16)
      Some(((bits & 0x3fff) + 1, ((bits >> 14) & 0x3fff) + 1))
    } else if is_ascii(12, "VP8X") {
      Some((le24(24) + 1, le24(27) + 1))
    } else {
      None
    }
  } else if length >= 4 && at(0) == 0xFF && at(1) == 0xD8 {
    jpeg_pixel_size(bytes)
  } else {
    None
  }
  match size {
    Some((width, height)) if width > 0 && height > 0 => size
    _ => None
  }
}

///|
/// A JPEG's size, from the first start-of-frame segment.
fn jpeg_pixel_size(bytes : Bytes) -> (Int32, Int32)? {
  let length = bytes.length()
  let mut index = 2
  while index + 9 < length {
    guard bytes[index].to_int() == 0xFF else { return None }
    let marker = bytes[index + 1].to_int()
    match marker {
      // Fill bytes before a marker.
      0xFF => index += 1
      // Markers that stand alone, without a length.
      0x01 | 0xD0..<=0xD8 => index += 2
      // Start of frame: every SOFn except the DHT, JPG and DAC markers.
      0xC0..<=0xCF if marker != 0xC4 && marker != 0xC8 && marker != 0xCC => {
        // A frame header holds at least precision, height, width and the
        // component count (8 bytes with its length); a shorter segment is
        // malformed, and its "size" would be the next segment's bytes.
        let segment = (bytes[index + 2].to_int() << 8) |
          bytes[index + 3].to_int()
        guard segment >= 8 else { return None }
        let height = (bytes[index + 5].to_int() << 8) |
          bytes[index + 6].to_int()
        let width = (bytes[index + 7].to_int() << 8) | bytes[index + 8].to_int()
        return Some((width, height))
      }
      _ => {
        let segment = (bytes[index + 2].to_int() << 8) |
          bytes[index + 3].to_int()
        guard segment >= 2 else { return None }
        index += 2 + segment
      }
    }
  }
  None
}

///|
test "image_pixel_size reads PNG, GIF, WebP and JPEG headers" {
  // A 1×1 PNG.
  let png = @base64.decode(
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/iZk9HQAAAABJRU5ErkJggg==",
  )
  assert_eq(image_pixel_size(png), Some((1, 1)))
  let gif = b"GIF89a\x40\x01\xf0\x00\x00\x00"
  assert_eq(image_pixel_size(gif), Some((320, 240)))
  let vp8x = b"RIFF\x00\x00\x00\x00WEBPVP8X\x0a\x00\x00\x00\x00\x00\x00\x00\x7f\x02\x00\xdf\x01\x00\x00\x00"
  assert_eq(image_pixel_size(vp8x), Some((640, 480)))
  // SOI, an APP0 segment of length 4, then SOF0 for 64 wide, 48 high.
  let jpeg = b"\xff\xd8\xff\xe0\x00\x04\x00\x00\xff\xc0\x00\x11\x08\x00\x30\x00\x40\x03\x00\x00"
  assert_eq(image_pixel_size(jpeg), Some((64, 48)))
  assert_eq(image_pixel_size(b"not an image"), None)
  assert_eq(image_pixel_size(b"\x89PNG"), None)
  // A frame segment too short to hold a size is not read past its end.
  assert_eq(
    image_pixel_size(
      b"\xff\xd8\xff\xc0\x00\x02\xff\xe0\x00\x10\x4a\x46\x49\x46\x00\x01",
    ),
    None,
  )
}

///|
test "image_tool_header reads the image tool's own header only" {
  guard image_tool_header(
      "Image: /repo/assets/logo.png\nimage/png, 42260 bytes",
    )
    is Some(header) else {
    fail("no header")
  }
  assert_eq(header.path, "/repo/assets/logo.png")
  assert_true(header.describes("image/png", 42260))
  assert_true(!header.describes("image/png", 42261))
  assert_true(!header.describes("image/jpeg", 42260))
  assert_true(
    image_tool_header("Image: /a.png\nimage/png, 12 bytes\nmore") is None,
  )
  assert_true(image_tool_header("Image: shown below") is None)
  assert_true(image_tool_header("Image: /a.png\nimage/png, many bytes") is None)
}

///|
test "byte_size_label and basename" {
  assert_eq(byte_size_label(812), "812 B")
  assert_eq(byte_size_label(42260), "41.3 KiB")
  assert_eq(byte_size_label(2 * 1024 * 1024), "2.0 MiB")
  assert_eq(basename("/repo/assets/logo.png"), "logo.png")
  assert_eq(basename("logo.png"), "logo.png")
  assert_eq(basename("C:\\repo\\assets\\logo.png"), "logo.png")
}

///|
test "data_url_image_facts reads size and type without decoding everything" {
  let url = "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/iZk9HQAAAABJRU5ErkJggg=="
  guard data_url_image_facts(url) is Some(facts) else { fail("no facts") }
  assert_eq(facts.media_type, "image/png")
  assert_eq(facts.byte_count, 70)
  assert_eq(facts.size, Some((1, 1)))
  assert_true(data_url_image_facts("https://example.com/a.png") is None)
}
