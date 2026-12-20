# syntax

The editor's tokenizer registry. Languages and their tokenizers come from the
shared highlighting engine, `bobzhang/codemirror-lang`; this package keeps only
what is editor-specific: which language id each tokenizer factory serves,
change notifications, and the token color map.

## Tokenizers

An engine `Tokenizer` sees one line at a time, plus the state the previous line
left behind, and pushes tokens into a `TokenSink`. A language may also read a
bounded number of following lines through the sink (Markdown setext headings,
MoonBit's `#|` blocks). Token offsets are UTF-16 code units; gaps render as
plain text. The engine interns states per tokenizer, so each model, and each
standalone rendering, builds its own tokenizer from a registered factory.

The editor's languages are selected in
[`syntax/languages`](./languages/languages.mbt): MoonBit, JavaScript with its
TypeScript and JSON dialects, Markdown, the Moon configuration files, CSS with
SCSS and Less, HTML with its scripts and styles, SQL, TOML and YAML. Every
bundle that imports `syntax/languages` links all of them.
Hosts register the editor's model languages (`editor_language_ids`) with
`@syntax_languages.register_editor_languages`, or register their own
factories. Registering Markdown colours a model whose language is `markdown`
(a Markdown file shown as source); whether a Markdown file is rendered or
shown as source is the host's choice. Markdown code fences reach every
language by name through `create_tokenizer`. A small stateless tokenizer for tests lives in
[`examples/plain_tokenizer`](./examples/plain_tokenizer/README.mbt.md).

A registry miss is encoded by the model tokenization part as one default token
per line; `syntax` installs no fallback tokenizer.

## The registry

- `TokenizationRegistry` registers tokenizer factories by language id and
  emits `TokenizationChangedEvent { changed_languages, changed_color_map }`.
  Registration, replacement, explicit `handle_change`, and active removal emit
  exact language-id arrays with `changed_color_map=false`; disposing a stale
  registration is inert. A factory returns a shared highlighting engine
  tokenizer (`bobzhang/codemirror-lang/syntax`). The engine interns each
  tokenizer's states, so state ids mean nothing to another tokenizer:
  `create_tokenizer` calls the factory, and each model keeps its own tokenizer.
  `is_resolved` is always true because creating a tokenizer is synchronous.

`tokenization_registry` is process-wide. `Languages::set_tokens_provider`
forwards into it; `viewer/common/model` performs the state-threaded
per-line encoding, passive storage reads, and explicit/visible/background
demand scheduling. The examples below build their own registry so they do not
touch that process-wide value.

```mbt check
///|
/// A stateless engine tokenizer for the registry examples.
fn json_tokenizer() -> @highlight.Tokenizer {
  @highlight.Mode::new("json", initial=(), tokenize_line=(_, state, _) => state).tokenizer()
}

///|
test "registration and removal emit exact language-id arrays" {
  let registry = @syntax.TokenizationRegistry()
  let events = []
  registry.on_did_change(event => {
    events.push((event.changed_languages, event.changed_color_map))
  })
  |> ignore
  let registration = registry.register("json", json_tokenizer)
  let found = registry.create_tokenizer("json") is Some(_)
  let missing = registry.create_tokenizer("moonbit") is Some(_)
  registration.dispose()
  let after_removal = registry.create_tokenizer("json") is Some(_)
  // Disposing an already-removed registration is inert.
  registration.dispose()
  debug_inspect(
    (events, found, missing, after_removal),
    content=(
      #|([(["json"], false), (["json"], false)], true, false, false)
    ),
  )
}
```

`is_resolved` reports `true` for any language, registered or not, because there
is no asynchronous factory that could still be pending.

```mbt check
///|
test "is_resolved is unconditionally true" {
  let registry = @syntax.TokenizationRegistry()
  registry.register("json", json_tokenizer) |> ignore
  debug_inspect(
    (registry.is_resolved("json"), registry.is_resolved("never-registered")),
    content=(
      #|(true, true)
    ),
  )
}
```

Monaco's registry `Color[] | null` / `Color | null` surface is deliberately
reduced to `Array[String]?` / `String?`. Entries are retained, unparsed CSS
color expressions. `set_color_map(Array[String])` emits every active language
with `changed_color_map=true`; `get_color_map()` returns the retained option;
`get_default_background()` returns literal index 2 only when the array length
is greater than 2. No `Color` object behavior or identity is exposed.

```mbt check
///|
test "the color map is retained verbatim and index 2 is the default background" {
  let registry = @syntax.TokenizationRegistry()
  let before = (registry.get_color_map(), registry.get_default_background())
  registry.register("json", json_tokenizer) |> ignore
  let events = []
  registry.on_did_change(event => {
    events.push((event.changed_languages, event.changed_color_map))
  })
  |> ignore
  registry.set_color_map(["#000000", "#ffffff", "var(--editor-bg)"])
  let short = @syntax.TokenizationRegistry()
  short.set_color_map(["#000000", "#ffffff"])
  debug_inspect(
    (
      before,
      events,
      registry.get_color_map(),
      registry.get_default_background(),
      short.get_default_background(),
    ),
    content=(
      #|(
      #|  (None, None),
      #|  [(["json"], true)],
      #|  Some(["#000000", "#ffffff", "var(--editor-bg)"]),
      #|  Some("var(--editor-bg)"),
      #|  None,
      #|)
    ),
  )
}
```

`handle_change` is the explicit "these languages changed" signal for a caller
that mutated something the registry cannot observe itself.

```mbt check
///|
test "handle_change forwards the exact array it was given" {
  let registry = @syntax.TokenizationRegistry()
  let events = []
  registry.on_did_change(event => {
    events.push((event.changed_languages, event.changed_color_map))
  })
  |> ignore
  registry.handle_change(["moonbit", "json"])
  debug_inspect(
    events,
    content=(
      #|[(["moonbit", "json"], false)]
    ),
  )
}
```

## Boundaries

`syntax` depends on `base/common` and the engine's `syntax` package;
`syntax/languages` depends only on engine packages. Packages under
`syntax/examples/*` may be imported by reusable viewer packages only from test
modes. `syntax` owns neither diagnostics nor semantic tokens. The complete API
is `pkg.generated.mbti`.

This maps to `TokenizationRegistry` in `vs/editor/common/languages.ts` and
`common/tokenizationRegistry.ts`. Registration is synchronous: Monaco's
`registerFactory`/`getOrCreate` Promise surface is not emulated.

```sh
moon test --target wasm syntax
moon test --target wasm syntax/languages
```
