///|
type ImageFileCache = ImageFiles?

///|
/// Scoped to the client's endpoint and credentials, shared by with_options.
/// Keep only digests and expiring metadata after history is compacted.
priv struct ImageFiles {
  lock : @async.Mutex
  files : Map[Bytes, UploadedFile]
}

///|
fn inline_image(part : Json) -> (StringView, StringView)? {
  guard part is { "image_url": { "url": String(url), .. }, .. } &&
    url.strip_prefix("data:") is Some(value) &&
    value.has_prefix("image/") else {
    return None
  }
  value.split_once(";base64,")
}

///|
/// Change only the freshly encoded request, after role validation and before
/// chat retries. History must remain replayable with another key or provider.
async fn ImageFiles::replace_inline_images(
  self : ImageFiles,
  client : Client,
  body : Json,
) -> Unit {
  guard body is { "messages": Array(messages), .. } else { return }
  for message in messages {
    guard message is { "content": Array(parts), .. } else { continue }
    for i, part in parts {
      guard inline_image(part) is Some((media_type, data)) else { continue }
      let image = @protocol.Image::from_base64(media_type~, data)
      let id = self.file_id(client, image)
      parts[i] = { "type": "file", "file_id": id }
    }
  }
}

///|
async fn ImageFiles::file_id(
  self : ImageFiles,
  client : Client,
  image : @protocol.Image,
) -> String {
  let key = Bytes::from_array(@crypto.sha256(image.bytes))
  self.lock.acquire()
  defer self.lock.release()
  if self.files.get(key) is Some(file) &&
    file.expires_at is Some(expiry) &&
    expiry > @env.now().reinterpret_as_int64() / 1000 {
    return file.id
  }
  let file = client.upload_image(
    image.bytes,
    filename="image.\{image.media_type.strip_prefix("image/").unwrap()}",
    expires_after_seconds=3600,
  )
  self.files[key] = file
  file.id
}
