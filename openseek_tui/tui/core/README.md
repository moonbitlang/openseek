# moonbitlang/openseek_tui/tui/core

This package is the **vocabulary** of the Agent TUI — the nouns and verbs of a
conversation, with no rendering or IO attached. When the user submits something
it becomes an `Input`; when the loop needs to know what happened it reads an
`Event`; when a turn is committed to the scrolling history it becomes a
`TranscriptItem`. These are the types [`tui`](../) re-exports, so you usually
reach them as `@tui.Input`, `@tui.Event`, and so on.

Each renderable type knows how to project itself into a [`doc`](../doc/) `Doc`
(via `@doc.ToDoc`), so the UI can draw an item without `core` knowing anything
about terminals: the meaning lives here, the appearance lives in `doc`, `style`
and `highlight`.

## Usage

What the user submits, and what the loop receives:

```mbt
// `read_event` hands you one of these:
Event::Steer(Input::Prompt("hello"))     // submit now
Event::Queue(Input::Command("ls -la"))   // queue a shell command
Event::Interrupt                         // Ctrl-C / Esc
Event::Quit                              // Ctrl-D on empty input

let input = Input::Prompt("hello")
input.text()    // "hello"
input.prefix()  // "❯ " for Prompt, "$ " for Command
```

What you append to the transcript:

```mbt
TranscriptItem::Input(Input::Prompt("hi"))
TranscriptItem::Response("the answer")
TranscriptItem::Error("chat failed")
TranscriptItem::ToolCall(
  ToolCall::ToolCall(
    @doc.Text::plain("read file"),
    status=ToolStatus::Completed,
    details=[@doc.Text::plain("config.toml")],
  ),
)
```

`TranscriptItem` carries a `@doc.ToDoc` impl, so the UI renders an item for you
(`ui.append_item(...)`); to project one yourself, call
`@doc.ToDoc::to_doc(item)`. A submitted `Input` is rendered by committing it as
`TranscriptItem::Input(...)`. Tool styling comes from `ToolStatus` (completed,
failed).

A `Response` is coloured as Markdown by [`highlight`](../highlight/): headings,
links, inline code and quotes take their colours, and a fenced code block is
coloured in the language its fence names. Only colours change; the text,
Markdown markers included, is shown as written. A response is shown as plain
text when it is longer than 65,536 UTF-16 code units or has a line longer than
2,000, which keeps highlighting cheap for huge or dense replies, and when the
highlighter has no tokenizer for Markdown.
