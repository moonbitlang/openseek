# Plain tokenizer example

This package is a deliberately small engine tokenizer
(`bobzhang/codemirror-lang/syntax`). It is kept outside the main `syntax`
package so that package contains only the tokenizer registry.

`plain_tokenizer` is useful in examples and tests that need a concrete
tokenizer without choosing a real language. It is not the editor's automatic
fallback: when no tokenizer is registered, the model emits one default token
for the whole line without invoking this package.

Despite its name, the example performs lightweight MoonBit-ish highlighting.
It recognizes a fixed keyword list, identifiers, decimal numbers,
double-quoted strings with backslash escapes, `//` comments, and punctuation.
It is stateless, so every line ends in the tokenizer's initial state.

```mbt check
///|
test "the example applies generic classes and never changes state" {
  let tokenizer = @plain_tokenizer.plain_tokenizer()
  let sink = @highlight.TokenSink::new(Repair)
  let next = tokenizer.tokenize_line("let x = 1", tokenizer.initial, sink)
  debug_inspect(
    (
      sink
      .tokens()
      .to_owned()
      .map(token => (token.start, token.end, token.tag.to_string())),
      next == tokenizer.initial,
    ),
    content=(
      #|(
      #|  [
      #|    (0, 3, "keyword"),
      #|    (4, 5, "variable"),
      #|    (6, 7, "punctuation"),
      #|    (8, 9, "number"),
      #|  ],
      #|  true,
      #|)
    ),
  )
}
```

Each call returns a fresh tokenizer, so the function itself is the factory to
register when a test or example needs it:

```mbt check
///|
test "explicit registration" {
  let registry = @syntax.TokenizationRegistry()
  let registration = registry.register(
    "example", @plain_tokenizer.plain_tokenizer,
  )
  assert_true(registry.create_tokenizer("example") is Some(_))
  registration.dispose()
}
```
