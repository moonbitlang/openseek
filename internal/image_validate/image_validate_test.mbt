///|
fn sample_rgba(width : Int32, height : Int32) -> @images.Image {
  let img = @images.RGBA::new(@images.rect(0, 0, width, height))
  img.set(0, 0, { r: b'\x12', g: b'\x34', b: b'\x56', a: b'\xFF', })
  RGBA(img)
}

///|
test "validate accepts valid PNG, JPEG, GIF, and leaves WebP alone" {
  let rgba = sample_rgba(4, 3)
  let png_bytes = @png.encode(rgba)
  let jpeg_bytes = @jpeg.encode(rgba)
  let gif_bytes = @gif.encode(rgba)
  let webp_stub = b"RIFF\x10\x00\x00\x00WEBPVP8 "
  for bytes in [png_bytes, jpeg_bytes, gif_bytes, webp_stub] {
    let image = @protocol.Image::from_bytes(bytes)
    @image_validate.validate(image)
  }
}

///|
test "validate rejects truncated and corrupted PNG bytes" {
  let valid = @png.encode(sample_rgba(8, 8))
  // Header-only PNG signature passes protocol magic check but fails decode.
  let header_only = @protocol.Image::from_bytes(b"\x89PNG\r\n\x1a\n")
  let truncated = @protocol.Image::from_bytes(
    valid[:valid.length() - 12].to_owned(),
  )
  let flipped_arr = valid.to_array()
  let last_idat_byte = flipped_arr.length() - 15
  flipped_arr[last_idat_byte] = flipped_arr[last_idat_byte] ^ b'\xFF'
  let bad_crc = @protocol.Image::from_bytes(Bytes::from_array(flipped_arr))
  for bad in [header_only, truncated, bad_crc] {
    let rejected = try {
      @image_validate.validate(bad)
      false
    } catch {
      CorruptImage(media_type="image/png", ..) => true
      _ => false
    }
    assert_true(rejected)
  }
}

///|
test "validate rejects truncated JPEG and GIF bytes" {
  let valid_jpeg = @jpeg.encode(sample_rgba(8, 8))
  let valid_gif = @gif.encode(sample_rgba(8, 8))
  let bad_cases : Array[(Bytes, String)] = [
    (b"\xff\xd8\xff", "image/jpeg"),
    (valid_jpeg[:valid_jpeg.length() - 4].to_owned(), "image/jpeg"),
    (b"GIF89a", "image/gif"),
    (valid_gif[:valid_gif.length() - 1].to_owned(), "image/gif"),
    (valid_gif[:valid_gif.length() - 4].to_owned(), "image/gif"),
  ]
  for pair in bad_cases {
    let (bytes, expected_media_type) = pair
    let image = @protocol.Image::from_bytes(bytes)
    let rejected = try {
      @image_validate.validate(image)
      false
    } catch {
      CorruptImage(media_type~, ..) => media_type == expected_media_type
      _ => false
    }
    assert_true(rejected, msg=expected_media_type)
  }
}

///|
test "validate rejects animated GIF with damaged subsequent frame" {
  let frame = @gif.decode_all(@gif.encode(sample_rgba(4, 4))).images[0]
  let anim = @gif.encode_all({
    images: [frame, frame],
    delays: [10, 10],
    loop_count: 0,
    disposals: [@gif.DISPOSAL_NONE, @gif.DISPOSAL_NONE],
    config: { width: 4, height: 4, color_model: Paletted, },
    background_index: b'\x00',
  })
  // Valid 2-frame GIF passes.
  @image_validate.validate(@protocol.Image::from_bytes(anim))
  // Truncating inside the second frame (keeping frame 1 intact) must fail.
  let truncated_second = @protocol.Image::from_bytes(
    anim[:anim.length() - 6].to_owned(),
  )
  let rejected = try {
    @image_validate.validate(truncated_second)
    false
  } catch {
    CorruptImage(media_type="image/gif", ..) => true
    _ => false
  }
  assert_true(rejected)
}

///|
test "validate rejects images exceeding MaxImageDimension before full decode" {
  let wide_png = @png.encode(
    sample_rgba(@image_validate.MaxImageDimension + 1, 1),
  )
  let image = @protocol.Image::from_bytes(wide_png)
  let rejected = try {
    @image_validate.validate(image)
    false
  } catch {
    DimensionOutOfRange(media_type="image/png", width~, height=1) =>
      width == @image_validate.MaxImageDimension + 1
    _ => false
  }
  assert_true(rejected)
}
