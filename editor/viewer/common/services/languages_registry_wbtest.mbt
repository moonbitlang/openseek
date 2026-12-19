///|
test "codec Debug output is the numeric-id table" {
  let codec = LanguageIdCodec()
  codec.register("rust") |> ignore
  debug_inspect(
    codec,
    content=(
      #|[
      #|  "null",
      #|  "plaintext",
      #|  "moonbit",
      #|  "javascript",
      #|  "typescript",
      #|  "json",
      #|  "rust",
      #|]
    ),
  )
}

///|
test "a fresh codec is seeded with the built-in languages" {
  let codec = LanguageIdCodec()
  debug_inspect(
    ["null", "plaintext", "moonbit", "javascript", "typescript", "json"].map(name => {
      (name, codec.encode_language_id(name))
    }),
    content=(
      #|[
      #|  ("null", 0),
      #|  ("plaintext", 1),
      #|  ("moonbit", 2),
      #|  ("javascript", 3),
      #|  ("typescript", 4),
      #|  ("json", 5),
      #|]
    ),
  )
}

///|
test "unregistered encodes to 0 until register allocates an id" {
  let codec = LanguageIdCodec()
  let before = codec.encode_language_id("rust")
  let allocated = codec.register("rust")
  let after = codec.encode_language_id("rust")
  let again = codec.register("rust")
  debug_inspect((before, allocated, after, again), content="(0, 6, 6, 6)")
}

///|
test "separate codecs allocate independently" {
  let first = LanguageIdCodec()
  let second = LanguageIdCodec()
  let in_first = first.register("elm")
  debug_inspect((in_first, second.encode_language_id("elm")), content="(6, 0)")
}

///|
test "allocation stops at MAX_LANGUAGE_ID and further languages get the null id" {
  let codec = LanguageIdCodec()
  // Six built-ins occupy 0..=5; fill the rest of 0..=255 and overflow past it.
  let ids = Array::makei(300, index => codec.register("lang-\{index}"))
  for index, id in ids {
    let expected = if index + 6 <= MAX_LANGUAGE_ID { index + 6 } else { 0 }
    assert_eq(id, expected)
  }
  // Ids 0..=255 still round-trip; overflowed names are not recorded.
  assert_eq(codec.encode_language_id("moonbit"), 2)
  assert_eq(codec.register("lang-249"), MAX_LANGUAGE_ID)
  assert_eq(codec.encode_language_id("lang-249"), MAX_LANGUAGE_ID)
  assert_eq(codec.register("lang-250"), 0)
  assert_eq(codec.encode_language_id("lang-250"), 0)
  assert_eq(codec.language_id_to_language.length(), MAX_LANGUAGE_ID + 1)
}
