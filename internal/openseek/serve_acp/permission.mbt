///|
/// Why a question that cannot be answered with a plain yes was refused.
const WiderGrant : String = "OpenSeek refused this: the agent asked for a permission that lasts longer than this one action, which OpenSeek cannot grant yet."

///|
/// The question as the user sees it, from the request being answered.
/// `call` already includes the request, which wins over what the agent reported
/// about the call before. Those reports fill in what the request leaves out:
/// Codex sends an edit's diff and a tool's arguments with the call, then asks
/// with little more than its id.
fn permission_question(
  ask : @acp.PermissionAsk,
  option : @acp.PermissionOption,
  call~ : Call,
) -> @agent_runtime.ApprovalAsk {
  let tool = ask.tool
  let body : Array[String] = []
  if call.raw_input is Some(input) {
    body.push(
      match input {
        // Anything beside these two may widen what the command can do.
        { "command": String(command), "cwd": String(cwd), .. } if input
          is Object(fields) &&
          fields.length() == 2 => "\{command}\n\nin \{cwd}"
        input => input.stringify(indent=2)
      },
    )
  }
  if !tool.locations.is_empty() {
    body.push("Files:\n" + tool.locations.join("\n"))
  }
  let content = tool.content.unwrap_or([]).copy()
  for item in call.content {
    if !content.contains(item) {
      content.push(item)
    }
  }
  if content.is_empty() && call.raw_input is None {
    body.push("The agent did not say what exactly it would do.")
  }
  for item in content {
    match item {
      Text(text) => body.push(text)
      Diff(path~, old_text~, new_text~) =>
        body.push(
          match old_text {
            Some(old) => "\{path}\n--- before\n\{old}\n+++ after\n\{new_text}"
            None => "\{path} (new file)\n\{new_text}"
          },
        )
    }
  }
  let title = call.title.unwrap_or("Run a tool")
  {
    tool_name: call.name.unwrap_or(call.kind.unwrap_or("tool")),
    detail: "\{title}\nAllowing answers the agent: “\{option.name}”",
    body: if body.is_empty() {
      None
    } else {
      Some(body.join("\n\n"))
    },
  }
}
