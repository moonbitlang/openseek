// One prompt turn, translated: what the agent reports over ACP becomes the
// transcript items and wire events the native engine would have produced.
// Pure, so every ordering rule here is testable without an agent process.

///|
/// One thing for the serve loop to do, in order.
priv enum Effect {
  Append(@agent_session.SessionItem)
  Emit(@protocol.Event)
}

///|
/// A tool call as last reported. Agents describe a call piecemeal, so later
/// reports fill in or replace fields of earlier ones.
priv struct Call {
  id : String
  // What the agent said and thought before making the call.
  text : String
  thought : String
  mut name : String?
  mut title : String?
  mut kind : String?
  mut status : @acp.ToolStatus
  mut content : Array[@acp.ToolContent]
  mut raw_input : Json?
  mut raw_output : Json?
  terminal : StringBuilder
  // Why openseek refused the call, when it did.
  mut refusal : String?
  // The tool name the transcript has for this call, once it is recorded.
  mut recorded : String?
}

///|
fn Call::Call(id : String, text~ : String, thought~ : String) -> Call {
  {
    id,
    text,
    thought,
    name: None,
    title: None,
    kind: None,
    status: Pending,
    content: [],
    raw_input: None,
    raw_output: None,
    terminal: StringBuilder(),
    refusal: None,
    recorded: None,
  }
}

///|
fn Call::merge(self : Call, report : @acp.ToolCall) -> Unit {
  if report.name is Some(_) {
    self.name = report.name
  }
  if report.title is Some(_) {
    self.title = report.title
  }
  if report.kind is Some(_) {
    self.kind = report.kind
  }
  if report.status is Some(status) {
    self.status = status
  }
  if report.content is Some(content) {
    self.content = content
  }
  if report.raw_input is Some(_) {
    self.raw_input = report.raw_input
  }
  if report.raw_output is Some(_) {
    self.raw_output = report.raw_output
  }
  if report.terminal_output is Some((text, continues)) {
    if !continues {
      self.terminal.reset()
    }
    self.terminal.write_string(text)
  }
}

///|
fn Call::settled(self : Call) -> Bool {
  self.status is (Completed | Failed)
}

///|
fn Call::diffs(self : Call) -> Array[(String, String?, String)] {
  self.content.filter_map(item => {
    match item {
      Diff(path~, old_text~, new_text~) => Some((path, old_text, new_text))
      Text(_) => None
    }
  })
}

///|
/// Whether the call is described well enough to record. A recorded call
/// cannot be corrected, and an edit's diff arrives after its first report.
fn Call::ready(self : Call) -> Bool {
  self.settled() || self.kind != Some("edit") || !self.diffs().is_empty()
}

///|
/// The recorded tool name and arguments. A change with a diff uses the names
/// and fields of openseek's own editing tools, whose cards show it; anything
/// else keeps the agent's own words.
fn Call::describe(self : Call) -> (String, Json) {
  match self.diffs() {
    [(path, None, text)] => ("write", { "path": path, "content": text })
    [(path, Some(old), text)] =>
      ("edit", { "path": path, "old_string": old, "new_string": text })
    [] => {
      let fields : Map[String, Json] = Map([])
      if self.title is Some(title) {
        fields["title"] = Json(title)
      }
      match self.raw_input {
        Some(Object(input)) =>
          for key, value in input {
            fields[key] = value
          }
        Some(input) => fields["input"] = input
        None => ()
      }
      let name = self.name.unwrap_or(self.kind.unwrap_or("tool"))
      (name, Json::object(fields))
    }
    diffs =>
      (
        "multi_edit",
        {
          "edits": Json::array(
            diffs.map(diff => {
              let (path, old, text) = diff
              (
                {
                  "file": path,
                  "old_string": old.unwrap_or(""),
                  "new_string": text,
                } : Json)
            }),
          ),
        },
      )
  }
}

///|
/// What the call returned. One cut short keeps what it had printed.
fn Call::output(self : Call) -> String {
  if self.refusal is Some(reason) {
    return reason
  }
  let text = self.reported_output()
  if self.settled() {
    return text
  }
  let unfinished = "The turn ended before this call finished."
  if text.is_blank() {
    unfinished
  } else {
    "\{text}\n\{unfinished}"
  }
}

///|
/// The call's output, from wherever the agent put it.
fn Call::reported_output(self : Call) -> String {
  let text = self.content
    .filter_map(item => if item is Text(text) { Some(text) } else { None })
    .join("\n")
  if !text.is_blank() {
    return text
  }
  let terminal = self.terminal.to_string()
  if !terminal.is_blank() {
    return terminal
  }
  match self.raw_output {
    Some(String(text)) => text
    Some(Object(fields)) if fields.is_empty() => ""
    Some(value) => value.stringify()
    None => ""
  }
}

///|
/// The state of one turn.
///
/// The transcript allows one response at a time: an `Assistant` item, then
/// the results of every call it made. ACP agents may overlap calls, so a call
/// that starts while another is running waits, and is recorded when that one
/// settles.
priv struct Turn {
  // Text and reasoning streamed since the last call started.
  text : StringBuilder
  thought : StringBuilder
  // The recorded call whose result is still to come.
  mut running : Call?
  // Calls reported and not recorded, in the order they started.
  waiting : Array[Call]
  // Calls already recorded with their results; late reports are dropped.
  done : Map[String, Unit]
  mut step : Int32
  // Set when the agent is done with the turn: it can ask nothing more.
  mut ending : Bool
}

///|
fn Turn::Turn() -> Turn {
  {
    text: StringBuilder(),
    thought: StringBuilder(),
    running: None,
    waiting: [],
    done: Map([]),
    step: 1,
    ending: false,
  }
}

///|
/// What opens the turn on the wire.
fn Turn::begin(self : Turn) -> Array[Effect] {
  [Emit(AgentStep(step=self.step))]
}

///|
/// Take what was streamed since the last call started.
fn Turn::take_streamed(self : Turn) -> (String, String) {
  let streamed = (self.text.to_string(), self.thought.to_string())
  self.text.reset()
  self.thought.reset()
  streamed
}

///|
/// Record one response, with the call it made if any.
fn respond(
  text : String,
  thought : String,
  call : Call?,
  out : Array[Effect],
) -> Unit {
  let tool_calls : Array[@deepseek.ToolCall] = match call {
    Some(call) => {
      let (name, arguments) = call.describe()
      call.recorded = Some(name)
      [ToolCall(id=call.id, name~, arguments=arguments.stringify())]
    }
    None => []
  }
  out.push(
    Append(
      Assistant(
        AssistantMessage(
          text,
          tool_calls~,
          reasoning_content?=if thought.is_blank() {
            None
          } else {
            Some(thought)
          },
        ),
      ),
    ),
  )
  if !thought.is_blank() {
    out.push(Emit(ReasoningMessage(content=thought)))
  }
  if !text.is_blank() {
    out.push(Emit(AssistantMessage(content=text)))
  }
}

///|
/// Record the waiting `call`, which now runs.
fn Turn::start(self : Turn, call : Call, out : Array[Effect]) -> Unit {
  respond(call.text, call.thought, Some(call), out)
  self.running = Some(call)
}

///|
/// Record `call`'s result and open the next step. A call the agent never
/// finished counts as failed.
fn Turn::settle(self : Turn, call : Call, out : Array[Effect]) -> Unit {
  let content = call.output()
  let is_error = !(call.status is Completed)
  let tool_name = call.recorded.unwrap_or("tool")
  self.done[call.id] = ()
  self.running = None
  out.push(
    Append(
      Tool(
        ToolResult(
          tool_call_id=call.id,
          tool_name~,
          content=[Text(content)],
          is_error~,
          brief?=call.title,
        ),
      ),
    ),
  )
  out.push(
    Emit(
      ToolResult(
        tool_call_id=call.id,
        tool_name~,
        is_error~,
        content~,
        brief=call.title,
      ),
    ),
  )
  self.step += 1
  out.push(Emit(AgentStep(step=self.step)))
}

///|
/// Record whatever the calls' current state allows.
fn Turn::advance(self : Turn, out : Array[Effect]) -> Unit {
  for ;; {
    match self.running {
      Some(call) => {
        guard call.settled() else { return }
        self.settle(call, out)
      }
      None => {
        guard self.waiting is [call, ..] && call.ready() else { return }
        ignore(self.waiting.remove(0))
        self.start(call, out)
      }
    }
  }
}

///|
/// The unfinished call with this id, starting it if it is new.
fn Turn::call(self : Turn, id : String) -> Call {
  if self.running is Some(call) && call.id == id {
    return call
  }
  if self.waiting.iter().find_first(call => call.id == id) is Some(call) {
    return call
  }
  let (text, thought) = self.take_streamed()
  let call = Call(id, text~, thought~)
  self.waiting.push(call)
  call
}

///|
/// Take in the description of a call that a permission question carries, which
/// may be the first full one. Its text explains the question and must not pass
/// for the call's output, so only a diff is kept from its content.
fn Turn::asked(self : Turn, tool : @acp.ToolCall) -> Array[Effect] {
  let diffs = tool.content.unwrap_or([]).filter(item => item is Diff(..))
  self.update(
    ToolCall({
      ..tool,
      content: if diffs.is_empty() {
        None
      } else {
        Some(diffs)
      },
    }),
  )
}

///|
/// Take in one update.
fn Turn::update(self : Turn, update : @acp.Update) -> Array[Effect] {
  let out : Array[Effect] = []
  match update {
    MessageChunk(text) =>
      if text != "" {
        self.text.write_string(text)
        out.push(Emit(AssistantDelta(content=text)))
      }
    ThoughtChunk(text) =>
      if text != "" {
        self.thought.write_string(text)
        out.push(Emit(ReasoningDelta(content=text)))
      }
    ToolCall(report) =>
      if !self.done.contains(report.id) {
        self.call(report.id).merge(report)
        self.advance(out)
      }
    SessionTitle(_) | Ignored => ()
  }
  out
}

///|
/// Note on the unfinished call `id` that openseek refused it, so its result
/// says so instead of suggesting the user did.
fn Turn::refuse(self : Turn, id : String, reason : String) -> Unit {
  if !self.done.contains(id) {
    self.call(id).refusal = Some(reason)
  }
}

///|
/// How the turn is sealed.
priv enum Ending {
  Finished
  Interrupted
  Failed(String)
}

///|
/// Close the turn: settle calls that will get no result, record the last
/// response, then the terminal item and its event.
fn Turn::finish(self : Turn, ending : Ending) -> Array[Effect] {
  let out : Array[Effect] = []
  for ;; {
    if self.running is Some(call) {
      self.settle(call, out)
    } else if !self.waiting.is_empty() {
      self.start(self.waiting.remove(0), out)
    } else {
      break
    }
  }
  // Only what follows the last call answers the user; text before a call was
  // narration and is recorded with it.
  let (answer, thought) = self.take_streamed()
  if !answer.is_blank() || !thought.is_blank() {
    respond(answer, thought, None, out)
  }
  match ending {
    Finished => {
      out.push(Append(Terminal(Finished(answer))))
      out.push(Emit(AgentFinished(answer~)))
    }
    Interrupted => {
      out.push(Append(Terminal(Interrupted("interrupted"))))
      out.push(Emit(AgentAborted(reason="interrupted")))
    }
    Failed(error) => {
      out.push(Append(Terminal(Failed(error))))
      out.push(Emit(TurnFailed(error~, http_status=None, error_code=None)))
    }
  }
  out
}
