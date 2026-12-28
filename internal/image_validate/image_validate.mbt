///|
/// Maximum width or height (in pixels) accepted for validated raster images.
/// Matches the DeepSeek vision single-side limit so oversized images fail
/// before entering session history.
pub const MaxImageDimension : Int32 = 8192

///|
/// Maximum decoded pixel count accepted during full raster validation.
pub const MaxImagePixels : Int32 = MaxImageDimension * MaxImageDimension

///|
/// Structural or decoding failure detected when validating an image payload.
#derive(Debug, Eq)
pub(all) suberror ImageValidationError {
  CorruptImage(media_type~ : String, detail~ : String)
  DimensionOutOfRange(media_type~ : String, width~ : Int32, height~ : Int32)
}

///|
pub impl Show for ImageValidationError with fn output(self, logger) {
  match self {
    CorruptImage(media_type~, detail~) =>
      logger.write_string("corrupt or truncated \{media_type} image: \{detail}")
    DimensionOutOfRange(media_type~, width~, height~) =>
      if width <= 0 || height <= 0 {
        logger.write_string(
          "\{media_type} image has invalid dimensions \{width}x\{height}",
        )
      } else {
        logger.write_string(
          "\{media_type} image dimensions \{width}x\{height} exceed the \{MaxImageDimension}x\{MaxImageDimension} limit",
        )
      }
  }
}

///|
fn check_dimensions(
  media_type : String,
  config : @images.Config,
) -> Unit raise ImageValidationError {
  let width = config.width
  let height = config.height
  if width <= 0 ||
    height <= 0 ||
    width > MaxImageDimension ||
    height > MaxImageDimension {
    raise DimensionOutOfRange(media_type~, width~, height~)
  }
}

///|
/// Validate PNG, JPEG, and GIF image bytes by checking header dimensions and
/// running a bounded full decode. WebP validation is handled separately and
/// passes through here.
pub fn validate(image : @protocol.Image) -> Unit raise ImageValidationError {
  let media_type = image.media_type
  match media_type {
    "image/png" => {
      let config = @png.decode_config(image.bytes) catch {
        error => raise CorruptImage(media_type~, detail="\{error}")
      }
      check_dimensions(media_type, config)
      ignore(
        @png.decode(image.bytes, max_pixels=MaxImagePixels) catch {
          error => raise CorruptImage(media_type~, detail="\{error}")
        },
      )
    }
    "image/jpeg" => {
      let config = @jpeg.decode_config(image.bytes) catch {
        error => raise CorruptImage(media_type~, detail="\{error}")
      }
      check_dimensions(media_type, config)
      ignore(
        @jpeg.decode(image.bytes, max_pixels=MaxImagePixels) catch {
          error => raise CorruptImage(media_type~, detail="\{error}")
        },
      )
    }
    "image/gif" => {
      let config = @gif.decode_config(image.bytes) catch {
        error => raise CorruptImage(media_type~, detail="\{error}")
      }
      check_dimensions(image.media_type, config)
      ignore(
        @gif.decode_all(image.bytes, max_pixels=MaxImagePixels) catch {
          error => raise CorruptImage(media_type~, detail="\{error}")
        },
      )
    }
    // WebP validation is intentionally left separate.
    _ => ()
  }
}

///|
/// Validate every image part carried by `content`.
pub fn validate_content(
  content : @protocol.Content,
) -> Unit raise ImageValidationError {
  for part in content.0 {
    if part is Image(image) {
      validate(image)
    }
  }
}
