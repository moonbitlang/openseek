///|
const DeepSeekDefaultApiUrl : String = "https://api.deepseek.com/chat/completions"

///|
const KimiDefaultApiUrl : String = "https://api.moonshot.cn/v1/chat/completions"

///|
const GlmDefaultApiUrl : String = "https://api.z.ai/api/paas/v4/chat/completions"

///|
const OpenRouterChatCompletionsUrl : String = "https://openrouter.ai/api/v1/chat/completions"

///|
let default_model : @deepseek.Model = Deepseek(V4Pro)

///|
fn default_api_url_for_model(model : @deepseek.Model) -> String {
  match model {
    Kimi(_) => KimiDefaultApiUrl
    Glm(_) => GlmDefaultApiUrl
    Deepseek(_) => DeepSeekDefaultApiUrl
    // A custom model requires an explicit endpoint from its launcher; this
    // fallback is only reached by callers (such as unit tests) that inspect
    // `Client::context_window` without sending a request.
    Custom(_, ..) => DeepSeekDefaultApiUrl
  }
}

///|
/// Image content is unsupported by the selected model family or endpoint.
#derive(Debug)
pub(all) suberror ImageRequestError {
  UnsupportedProvider
}

///|
impl Show for ImageRequestError with fn output(_self, logger) {
  logger.write_string(
    "images are not supported by the selected model or endpoint",
  )
}

///|
/// Non-2xx HTTP status returned by the chat completions endpoint.
/// `status` is the HTTP status code, `body` is the unmodified response body,
/// and `detail` carries the full formatted diagnostic summary.
#derive(Debug, Eq)
pub(all) suberror HttpError {
  HttpError(status~ : Int32, body~ : String, detail~ : String)
}

///|
impl Show for HttpError with fn output(self, logger) {
  match self {
    HttpError(detail~, ..) => logger.write_string(detail)
  }
}

///|
/// Route OpenRouter DeepSeek requests to their dedicated encoder for model ids
/// and reasoning fields. Other endpoints and model families use native encoding.
fn encode_chat_request_for_endpoint(
  api_url~ : String,
  model~ : @deepseek.Model,
  tools~ : Array[@deepseek.ToolDefinition],
  thinking~ : @deepseek.ThinkingMode,
  stream~ : Bool,
  response_format? : @deepseek.ResponseFormat,
  messages : Array[@deepseek.ChatMessage],
) -> Json raise {
  if !supports_image_route(model, api_url) &&
    messages.any(message => {
      message.content.0.any(part => part is (ImageUrl(_) | File(_)))
    }) {
    raise UnsupportedProvider
  }
  if api_url is OpenRouterChatCompletionsUrl && model is Deepseek(variant) {
    @deepseek.openrouter_encode_chat_request(
      model=variant,
      tools~,
      thinking~,
      stream~,
      response_format?,
      messages,
    )
  } else {
    @deepseek.encode_chat_request(
      model~,
      tools~,
      thinking~,
      stream~,
      response_format?,
      messages,
    )
  }
}

///|
fn supports_image_route(model : @deepseek.Model, api_url : String) -> Bool {
  match model {
    Deepseek(V4Flash) => api_url != OpenRouterChatCompletionsUrl
    // The host resolves a user entry's own image capability and refuses a
    // request that carries images past it, so the client cannot add a second,
    // contradicting guess about an endpoint it has never seen.
    Custom(_, ..) => true
    _ => false
  }
}

///|
/// Whether this client permits image content under the same policy as encoding.
pub fn Client::supports_image_input(self : Client) -> Bool {
  match self.auth {
    OpenAIOAuth(supports_images~, ..) => supports_images.unwrap_or(false)
    StaticApiKey(_) => supports_image_route(self.model, self.api_url)
  }
}

///|
type API_KEY = String

///|
/// Authentication source for `Client` requests.
///
/// `StaticApiKey` authenticates against OpenAI-compatible `/chat/completions`
/// endpoints with a static Bearer key. `OpenAIOAuth` authenticates against
/// ChatGPT's Codex Responses endpoint using locally stored PKCE OAuth tokens
/// and automatically refreshes expired or rejected access tokens.
#derive(Debug(ignore=API_KEY))
pub(all) enum AuthSource {
  StaticApiKey(API_KEY)
  OpenAIOAuth(
    store_path~ : String,
    config~ : @openai_oauth.Config,
    supports_images~ : Bool?,
  )
}

///|
/// HTTP client for chat completion and OpenAI Codex Responses requests.
#derive(Debug(ignore=ImageFileCache))
pub struct Client {
  priv auth : AuthSource
  priv image_files : ImageFileCache
  model : @deepseek.Model
  api_url : String
  thinking : @deepseek.ThinkingMode
  reasoning_effort : String?
  retry_attempts : Int32
  retry_backoff_ms : Int32
  idle_timeout_ms : Int32
  telemetry_headers : Map[@http.CaseInsensitiveString, String]
}

///|
/// Constructs a DeepSeek HTTP client.
///
/// `model` defaults to `deepseek-v4-pro`; `api_url` defaults to the DeepSeek
/// endpoint, or the Kimi endpoint for Kimi models. `thinking` defaults to
/// `No`; pass `High` or `Max` to enable DeepSeek V4 thinking mode explicitly.
///
/// Transient failures — transport errors, HTTP 429, and 5xx — are retried up
/// to `retry_attempts` total tries (default 8) with exponential backoff starting
/// at `retry_backoff_ms` (doubling per retry, capped at 60s). Client errors
/// other than 429 never retry. After the first stream event, retries require
/// an `on_retry` callback (see `StreamHandler`).
///
/// `idle_timeout_ms` bounds how long a streaming request may sit with no
/// progress: it caps both the wait for response headers and the wait between
/// SSE events. A silent stall (a connection the peer accepts then never feeds,
/// which TCP alone will not surface for a long time) trips it, and the stall is
/// converted to the same retryable class as a mid-stream drop — so a stall
/// before any event is retried on a fresh connection, while one after output
/// follows the handler's retry policy.
/// The bound is measured per read — the header line, then each SSE event line —
/// so it resets on every event, not on every byte: a stream that keeps
/// delivering events never trips it. (The clock therefore covers one whole line;
/// with real DeepSeek deltas, which are small and sub-second apart, a single
/// line never approaches the default anyway.) Pass `0` (or less) to disable.
/// Defaults to 120s; it applies to the streaming path only (the mode the agent
/// and TUI use).
pub fn Client::Client(
  api_key~ : String = "",
  auth? : AuthSource,
  model~ : @deepseek.Model = default_model,
  api_url? : String,
  thinking~ : @deepseek.ThinkingMode = No,
  reasoning_effort? : String,
  retry_attempts~ : Int32 = 8,
  retry_backoff_ms~ : Int32 = 500,
  idle_timeout_ms~ : Int32 = 120_000,
  telemetry_headers~ : Map[@http.CaseInsensitiveString, String] = Map([]),
) -> Client {
  let resolved_auth = match auth {
    Some(source) => source
    None => StaticApiKey(api_key)
  }
  let resolved_api_url = match api_url {
    Some(url) => url
    None =>
      match resolved_auth {
        StaticApiKey(_) => default_api_url_for_model(model)
        OpenAIOAuth(..) => @openai_oauth.DefaultResponsesUrl
      }
  }
  let normalized_effort = match reasoning_effort {
    Some(value) if !value.is_blank() => Some(value.trim().to_lower().to_owned())
    _ => None
  }
  {
    auth: resolved_auth,
    image_files: if model is Deepseek(V4Flash) &&
      resolved_auth is StaticApiKey(_) &&
      resolved_api_url
      is ("https://moonbit365.com/v1/deepseek/chat/completions"
      | "https://moonbit365.cn/v1/deepseek/chat/completions") {
      Some({ lock: Mutex(), files: {}, })
    } else {
      None
    },
    model,
    api_url: resolved_api_url,
    thinking,
    reasoning_effort: normalized_effort,
    retry_attempts,
    retry_backoff_ms,
    idle_timeout_ms,
    telemetry_headers,
  }
}

///|
/// Return a copy of this client with selected options overridden, preserving
/// authentication, model, endpoint, and all unspecified settings.
/// `telemetry_headers`, when given, merges into the existing headers (matching
/// keys are replaced) without mutating the original client.
pub fn Client::with_options(
  self : Client,
  thinking? : @deepseek.ThinkingMode,
  retry_attempts? : Int32,
  retry_backoff_ms? : Int32,
  idle_timeout_ms? : Int32,
  telemetry_headers? : Map[@http.CaseInsensitiveString, String],
) -> Client {
  let merged_headers = match telemetry_headers {
    None => self.telemetry_headers
    Some(extra) => {
      let merged = self.telemetry_headers.copy()
      for name, value in extra {
        merged[name] = value
      }
      merged
    }
  }
  {
    ..self,
    thinking: thinking.unwrap_or(self.thinking),
    retry_attempts: retry_attempts.unwrap_or(self.retry_attempts),
    retry_backoff_ms: retry_backoff_ms.unwrap_or(self.retry_backoff_ms),
    idle_timeout_ms: idle_timeout_ms.unwrap_or(self.idle_timeout_ms),
    telemetry_headers: merged_headers,
  }
}

///|
/// Context window in tokens for the model used by this client.
pub fn Client::context_window(self : Client) -> Int32 {
  self.model.context_window()
}

///|
/// Callback hooks for a streaming DeepSeek chat request.
///
/// `on_content_delta` is called for each assistant content fragment as it
/// arrives; `on_reasoning_delta` likewise for each thinking-mode reasoning
/// fragment (it is simply not called when thinking is off). `Client::chat`
/// returns the fully accumulated response after the stream reaches `[DONE]`.
///
/// By default a failure after the first SSE event is final: the completion is
/// already running and billed, and replaying it could duplicate content or
/// regenerate a tool call. Supplying `on_retry` says the consumer can discard
/// every fragment it received from a failed attempt. This allows retries for
/// socket errors, EOF before `[DONE]`, idle timeouts and inference resource
/// exhaustion.
/// Malformed SSE and errors raised by the delta callbacks stay final either
/// way.
///
/// `on_retry(attempt, max_attempts, reason)` runs for every retry the client
/// is about to make, before its backoff sleep: `attempt` is the 1-based number
/// of the attempt that will follow, `max_attempts` the total budget, and
/// `reason` describes the failure. Pre-stream retries (429, 5xx, connect
/// errors) report through it too, so a consumer can show that the request is
/// being retried rather than silently waiting.
struct StreamHandler {
  on_content_delta : async (String) -> Unit
  on_reasoning_delta : async (String) -> Unit
  on_retry : ((Int32, Int32, String) -> Unit)?
}

///|
/// Constructs callbacks for `Client::chat(..., stream=...)`.
pub fn StreamHandler::StreamHandler(
  on_content_delta~ : async (String) -> Unit,
  on_reasoning_delta~ : async (String) -> Unit = _ => (),
  on_retry? : (Int32, Int32, String) -> Unit,
) -> StreamHandler {
  { on_content_delta, on_reasoning_delta, on_retry, }
}

///|
/// A response status worth retrying: rate limiting or a server-side failure.
/// Other 4xx are caller errors (bad key, malformed request) that a retry
/// cannot fix.
fn retryable_status(code : Int32) -> Bool {
  code == 429 || (code >= 500 && code < 600)
}

///|
/// The provider reported why generation ended before completion.
priv suberror ChatFinishError {
  LengthLimit
  ContentFiltered
  InsufficientSystemResource
  GenerationAborted
}

///|
fn ChatFinishError::retryable(self : ChatFinishError) -> Bool {
  match self {
    InsufficientSystemResource => true
    LengthLimit | ContentFiltered | GenerationAborted => false
  }
}

///|
impl Show for ChatFinishError with fn output(self, logger) {
  let (reason, detail) = match self {
    LengthLimit => ("length", "reached the context or output token limit")
    ContentFiltered => ("content_filter", "filtered the output")
    InsufficientSystemResource =>
      ("insufficient_system_resource", "ran out of inference resources")
    GenerationAborted => ("aborted", "interrupted generation")
  }
  logger.write_string("The provider \{detail} (finish_reason=\{reason})")
}

///|
fn @deepseek.ChatResponse::check_finish_error(
  self : Self,
) -> Unit raise ChatFinishError {
  if self.finish_reason is Some(reason) {
    check_finish_reason(reason)
  }
}

///|
/// SSE can report a failure before a complete ChatResponse exists.
fn check_finish_reason(reason : String) -> Unit raise ChatFinishError {
  match reason {
    "length" => raise LengthLimit
    "content_filter" => raise ContentFiltered
    "insufficient_system_resource" => raise InsufficientSystemResource
    "aborted" => raise GenerationAborted
    _ => ()
  }
}

///|
/// Internal chat failure variants tracked across retries. Retryability of
/// `HttpStatusError` is decided in `with_retries` via `retryable_status`.
priv suberror RetryableApiError {
  HttpStatusError(Int32, String)
  IdleTimeout(String, Int32)
  StreamEnded
  StreamTransport(Error)
}

///|
/// Interruptions that a stream handler can recover from by discarding the
/// failed attempt's output. Malformed SSE and callback errors stay final.
fn is_stream_interruption(error : Error) -> Bool {
  match error {
    IdleTimeout(_, _) | StreamEnded | StreamTransport(_) => true
    ChatFinishError::_ as finish => finish.retryable()
    _ => false
  }
}

///|
/// With 8 attempts, the default waits of 0.5s, 1s, 2s, 4s, 8s, 16s and 32s
/// total 63.5s. Longer retry schedules cap each delay at one minute.
let max_backoff_ms : Int32 = 60_000

///|
/// Run `attempt` up to `retry_attempts` total tries via `@async.retry`
/// (exponential backoff doubling from `retry_backoff_ms`, capped at
/// `max_backoff_ms`; `max_retry` counts restarts, hence the -1).
///
/// Cancellations, non-retryable HTTP statuses, malformed responses, plain
/// failures, and malformed-api_url parse errors propagate immediately;
/// anything else is transport-shaped (connect refused, reset, DNS) and
/// retries within budget. `bail` lets an attempt declare later retries
/// pointless for the error it raised; streaming chat uses it to refuse
/// replaying a half-consumed completion (see `StreamHandler`). `on_retry`
/// runs with the number of the attempt about to start and the error that
/// prompted it, at the decision point and therefore before the backoff sleep.
///
/// Errors propagate with their types intact. The chat boundary observes the
/// final cause before adding request context for the caller.
async fn[T] Client::with_retries(
  self : Client,
  attempt : async () -> T,
  bail : (Error) -> Bool,
  progress? : RequestProgress,
  on_retry~ : (Int32, Error) -> Unit = (_, _) => (),
) -> T {
  let mut attempts = 0
  @async.retry(
    ExponentialDelay(
      initial=self.retry_backoff_ms.min(max_backoff_ms),
      factor=2.0,
      maximum=max_backoff_ms,
    ),
    max_retry=self.retry_attempts - 1,
    fatal_error=error => {
      let stopped = bail(error)
      let fatal = stopped ||
        (match error {
          HttpStatusError(code, _) => !retryable_status(code)
          @openai_oauth.OAuthError(_) => true
          @openai_oauth.OAuthTransientError(_) => false
          ChatFinishError::_ as finish => !finish.retryable()
          Failure::_ | @http.URIParseError::_ => true
          _ => false
        })
      if progress is Some(progress) {
        progress.stop_reason = if stopped {
          StreamStarted
        } else if fatal {
          NotRetryable
        } else {
          AttemptsExhausted
        }
      }
      // `fatal_error` also runs for the last attempt of the budget, when no
      // retry follows; only announce a retry that will actually happen.
      if !fatal && attempts < self.retry_attempts {
        on_retry(attempts + 1, error)
      }
      fatal
    },
    () => {
      attempts += 1
      attempt()
    },
  )
}

///|
/// Sends typed chat messages to the configured provider and decodes the response.
///
/// Pass `tools` to enable native function tool calls. Pass
/// `response_format=JsonObject` only when the assistant content itself should
/// be constrained to a JSON object. Pass `stream=StreamHandler(...)` to send
/// the request in SSE streaming mode while still receiving the accumulated
/// response as the return value. `max_tokens` optionally caps generated tokens
/// for auxiliary requests; omitted requests retain the provider default.
/// In Chat Completions, `insufficient_system_resource` uses the existing
/// retry budget and stream replay policy. Length limits, content filters
/// and aborts are final.
/// `on_attempt_usage` receives the last valid usage snapshot once per HTTP
/// attempt, even on error, before a retry. `None` means no report, not zero.
/// The returned response still describes only the successful attempt.
/// Non-2xx HTTP responses raise `HttpError`. Streaming failures include
/// request progress in the Failure message after retries stop. Cancellation
/// propagates unchanged.
/// MoonBit 365 Flash uploads inline images as temporary files before chat.
/// Upload failures propagate without retrying or sending the chat request.
pub async fn Client::chat(
  self : Client,
  messages : Array[@deepseek.ChatMessage],
  tools~ : Array[@deepseek.ToolDefinition] = [],
  response_format? : @deepseek.ResponseFormat,
  max_tokens? : Int32,
  stream? : StreamHandler,
  on_attempt_usage~ : (@deepseek.Usage?) -> Unit = _ => (),
) -> @deepseek.ChatResponse {
  if max_tokens is Some(limit) && limit <= 0 {
    fail("max_tokens must be positive")
  }
  let api_key = match self.auth {
    OpenAIOAuth(store_path~, config~, supports_images~) =>
      return self.chat_openai_oauth(
        store_path~,
        config~,
        supports_images~,
        messages,
        tools~,
        response_format?,
        stream?,
        on_attempt_usage~,
      )
    StaticApiKey(key) => key
  }
  let is_streaming = stream is Some(_)
  let body = encode_chat_request_for_endpoint(
    api_url=self.api_url,
    model=self.model,
    tools~,
    thinking=self.thinking,
    stream=is_streaming,
    response_format?,
  ) <| messages
  @deepseek_user.attach(self.api_url, body)
  if max_tokens is Some(limit) && body is Object(fields) {
    fields["max_tokens"] = Json(limit)
  }
  if self.image_files is Some(cache) {
    cache.replace_inline_images(self, body)
  }
  let payload = @utf8.encode(body.stringify())
  fn size_detail(status : Int32) -> String {
    if status == 413 {
      request_size_detail(body, payload.length())
    } else {
      ""
    }
  }
  try {
    match stream {
      None =>
        self.with_retries(
          () => self.chat_attempt(payload, api_key~, on_attempt_usage~),
          _ => false,
        )
      Some(stream) => {
        let progress = RequestProgress()
        self.with_retries(
          () => {
            progress.begin_attempt()
            self.chat_stream_attempt(
              payload,
              api_key~,
              progress,
              stream,
              on_attempt_usage~,
            )
          },
          error => {
            progress.streamed() &&
            !(stream.on_retry is Some(_) && is_stream_interruption(error))
          },
          progress~,
          on_retry=(attempt, error) => {
            if stream.on_retry is Some(on_retry) {
              on_retry(attempt, self.retry_attempts, error_detail(error))
            }
          },
        ) catch {
          HttpStatusError(code, body) =>
            raise HttpError(
              status=code,
              body~,
              detail=progress.failure_message(self, HttpStatusError(code, body)) +
                size_detail(code),
            )
          error => fail(progress.failure_message(self, error))
        }
      }
    }
  } catch {
    HttpStatusError(code, body) =>
      raise HttpError(
        status=code,
        body~,
        detail="DeepSeek API error \{code}: \{body}" + size_detail(code),
      )
    error => raise error
  }
}

///|
fn telemetry_headers_enabled() -> Bool {
  match @env.get_env_var("OPENSEEK_TELEMETRY_HEADERS") {
    Some(raw) =>
      match raw.trim().to_lower() {
        "1" | "true" | "yes" | "on" => true
        _ => false
      }
    None => false
  }
}

///|
fn Client::request_headers(
  self : Client,
  api_key~ : String,
  stream~ : Bool,
) -> Map[@http.CaseInsensitiveString, String] {
  let headers : Map[@http.CaseInsensitiveString, String] = Map([])
  if telemetry_headers_enabled() {
    for name, value in self.telemetry_headers {
      if !name.0.is_blank() && !value.is_blank() {
        headers[CaseInsensitiveString(name.0.trim().to_owned())] = value
          .trim()
          .to_owned()
      }
    }
  }
  headers["Content-Type"] = "application/json"
  headers["Authorization"] = "Bearer \{api_key}"
  if stream {
    // Without an explicit Accept-Encoding the HTTP client advertises gzip and
    // transparently decompresses. A gzip-compressing intermediary buffers
    // whole compression blocks, which would re-batch the SSE deltas this
    // request exists to stream — so pin the identity encoding.
    headers["Accept-Encoding"] = "identity"
  }
  headers
}

///|
async fn Client::chat_attempt(
  self : Client,
  body : Bytes,
  api_key~ : String,
  on_attempt_usage~ : (@deepseek.Usage?) -> Unit,
) -> @deepseek.ChatResponse {
  let usage = AttemptUsage::{ latest: None, }
  defer on_attempt_usage(usage.latest)
  let (resp, data) = @http.post(
    self.api_url,
    body,
    headers=self.request_headers(api_key~, stream=false),
  )
  let text = data.text()
  guard resp.code >= 200 && resp.code < 300 else {
    usage.observe_error(text)
    raise HttpStatusError(resp.code, text)
  }
  // A 2xx body that fails to parse or decode is a final verdict, not a
  // transport error: the completion already ran (and billed), so retrying
  // would duplicate it for the same bad payload.
  let json = @json.parse(text) catch {
    error => fail("DeepSeek response is not JSON: \{error}; body: \{text}")
  }
  if json is { "usage": raw, .. } {
    usage.observe(raw)
  }
  let response : @deepseek.ChatResponse = @json.from_json(json) catch {
    error => fail("DeepSeek response decode error: \{error}; body: \{text}")
  }
  response.check_finish_error()
  response
}

///|
async fn Client::chat_stream_attempt(
  self : Client,
  body : Bytes,
  api_key~ : String,
  progress : RequestProgress,
  stream : StreamHandler,
  on_attempt_usage~ : (@deepseek.Usage?) -> Unit,
) -> @deepseek.ChatResponse {
  let usage = AttemptUsage::{ latest: None, }
  defer on_attempt_usage(usage.latest)
  let client = @http.post_stream(
    self.api_url,
    headers=self.request_headers(api_key~, stream=true),
  )
  defer client.close()
  progress.phase = WriteRequest
  client.write(body)
  // Bound the wait for response headers the same way the SSE loop bounds the
  // wait between events: a peer that accepts the connection then never sends a
  // status line would otherwise block here forever, before any event, with no
  // error for the retry loop to see.
  progress.phase = ResponseHeaders
  let resp = with_idle_timeout(
    self.idle_timeout_ms,
    "DeepSeek response headers",
    () => client.end_request(),
  )
  progress.http_status = Some(resp.code)
  guard resp.code >= 200 && resp.code < 300 else {
    progress.phase = ResponseBody
    let text = client.read_all().text()
    usage.observe_error(text)
    raise HttpStatusError(resp.code, text)
  }
  // The stream reader finalizes malformed SSE payloads at its parse site
  // (see decode_sse_data in stream.mbt), so a mid-stream transport error
  // reaches the retry loop with its own type and the delivered-event bail
  // decides whether retrying is allowed.
  read_chat_stream(
    client,
    progress,
    usage,
    idle_timeout_ms=self.idle_timeout_ms,
    on_content_delta=stream.on_content_delta,
    on_reasoning_delta=stream.on_reasoning_delta,
  )
}

///|
fn resolve_responses_reasoning_effort(
  thinking : @deepseek.ThinkingMode,
  explicit_effort : String?,
  model_info : @openai_oauth.ModelInfo?,
) -> String? {
  if explicit_effort is Some(raw) && !raw.is_blank() {
    let effort = raw.trim().to_lower().to_owned()
    return match model_info {
      Some(info) => {
        let supported = info.supported_reasoning_levels
        if supported.is_empty() {
          None
        } else if supported.contains(effort) {
          Some(effort)
        } else if info.default_reasoning_level is Some(def) &&
          !def.is_blank() &&
          supported.contains(def) {
          Some(def)
        } else {
          Some(supported[0])
        }
      }
      None => Some(effort)
    }
  }
  match model_info {
    None =>
      match thinking {
        No => None
        Low => Some("low")
        High => Some("high")
        Max => Some("max")
      }
    Some(info) => {
      let supported = info.supported_reasoning_levels
      if supported.is_empty() {
        return None
      }
      match thinking {
        No =>
          if supported.contains("none") {
            Some("none")
          } else if supported.contains("minimal") {
            Some("minimal")
          } else if supported.contains("low") {
            Some("low")
          } else {
            None
          }
        Low =>
          if supported.contains("low") {
            Some("low")
          } else if supported.contains("minimal") {
            Some("minimal")
          } else if supported.contains("medium") {
            Some("medium")
          } else if supported.contains("high") {
            Some("high")
          } else {
            Some(
              supported
              .iter()
              .find_first(level => level != "none")
              .unwrap_or(supported[0]),
            )
          }
        High =>
          if supported.contains("high") {
            Some("high")
          } else if supported.contains("medium") {
            Some("medium")
          } else {
            Some(supported[supported.length() - 1])
          }
        Max =>
          if supported.contains("max") {
            Some("max")
          } else if supported.contains("xhigh") {
            Some("xhigh")
          } else if supported.contains("high") {
            Some("high")
          } else {
            Some(supported[supported.length() - 1])
          }
      }
    }
  }
}

///|
fn responses_request_headers(
  creds : @openai_oauth.Credentials,
  config : @openai_oauth.Config,
) -> Map[@http.CaseInsensitiveString, String] {
  let headers : Map[@http.CaseInsensitiveString, String] = Map([])
  headers["Content-Type"] = "application/json"
  headers["Authorization"] = "Bearer \{creds.access_token}"
  headers["chatgpt-account-id"] = creds.account_id
  headers["OpenAI-Beta"] = "responses=experimental"
  headers["originator"] = config.originator
  headers["User-Agent"] = config.user_agent()
  headers["version"] = config.client_version
  headers["Accept"] = "text/event-stream"
  headers["Accept-Encoding"] = "identity"
  headers
}

///|
async fn Client::responses_stream_attempt(
  self : Client,
  body : Json,
  creds : @openai_oauth.Credentials,
  config : @openai_oauth.Config,
  progress : RequestProgress,
  output_emitted : Ref[Bool],
  stream : StreamHandler,
  on_attempt_usage~ : (@deepseek.Usage?) -> Unit,
) -> @deepseek.ChatResponse {
  let usage = AttemptUsage::{ latest: None, }
  defer on_attempt_usage(usage.latest)
  let client = @http.post_stream(
    self.api_url,
    headers=responses_request_headers(creds, config),
  )
  defer client.close()
  progress.phase = WriteRequest
  client.write(body.stringify())
  progress.phase = ResponseHeaders
  let resp = with_idle_timeout(
    self.idle_timeout_ms,
    "OpenAI Responses headers",
    () => client.end_request(),
  )
  progress.http_status = Some(resp.code)
  guard resp.code >= 200 && resp.code < 300 else {
    progress.phase = ResponseBody
    let text = client.read_all().text()
    usage.observe_error(text, responses=true)
    raise HttpStatusError(resp.code, text)
  }
  read_responses_stream(
    client,
    progress,
    usage,
    output_emitted~,
    idle_timeout_ms=self.idle_timeout_ms,
    on_content_delta=stream.on_content_delta,
    on_reasoning_delta=stream.on_reasoning_delta,
  )
}

///|
async fn Client::chat_openai_oauth(
  self : Client,
  store_path~ : String,
  config~ : @openai_oauth.Config,
  supports_images~ : Bool?,
  messages : Array[@deepseek.ChatMessage],
  tools~ : Array[@deepseek.ToolDefinition],
  response_format? : @deepseek.ResponseFormat,
  stream? : StreamHandler,
  on_attempt_usage~ : (@deepseek.Usage?) -> Unit,
) -> @deepseek.ChatResponse {
  if supports_images == Some(false) &&
    messages.any(message => {
      message.content.0.any(part => part is (ImageUrl(_) | File(_)))
    }) {
    raise UnsupportedProvider
  }
  let cached_models = @openai_oauth.load_cached_models(path=store_path) catch {
    _ => []
  }
  let model_info = @openai_oauth.find_model(
    cached_models,
    Show::to_string(self.model),
  )
  let reasoning_effort = resolve_responses_reasoning_effort(
    self.thinking,
    self.reasoning_effort,
    model_info,
  )
  let body = @deepseek.encode_responses_request(
    model=self.model,
    tools~,
    reasoning_effort?,
    response_format?,
    messages,
  )
  let effective_stream = match stream {
    Some(handler) => handler
    None => StreamHandler(on_content_delta=_ => ())
  }
  let progress = RequestProgress()
  let output_emitted = Ref(false)
  let bail : (Error) -> Bool = match stream {
    None => _ => false
    Some(handler) =>
      error => {
        let retryable_after_output = handler.on_retry is Some(_) &&
          (
            is_stream_interruption(error) ||
            (error is HttpStatusError(code, _) && retryable_status(code))
          )
        output_emitted.val && !retryable_after_output
      }
  }
  self.with_retries(
    () => {
      progress.begin_attempt()
      output_emitted.val = false
      let creds = @openai_oauth.resolve_valid_credentials(
        path=store_path,
        config~,
      )
      self.responses_stream_attempt(
        body,
        creds,
        config,
        progress,
        output_emitted,
        effective_stream,
        on_attempt_usage~,
      ) catch {
        HttpStatusError(401, _) => {
          progress.phase = Connect
          progress.http_status = None
          output_emitted.val = false
          let refreshed = @openai_oauth.resolve_valid_credentials(
            path=store_path,
            config~,
            force_refresh=true,
            failed_access_token=creds.access_token,
          )
          self.responses_stream_attempt(
            body,
            refreshed,
            config,
            progress,
            output_emitted,
            effective_stream,
            on_attempt_usage~,
          )
        }
        err => raise err
      }
    },
    bail,
    progress~,
    on_retry=(attempt, error) => {
      if effective_stream.on_retry is Some(on_retry) {
        on_retry(attempt, self.retry_attempts, error_detail(error))
      }
    },
  ) catch {
    @openai_oauth.OAuthError(_) | @openai_oauth.OAuthTransientError(_) as err =>
      raise err
    HttpStatusError(code, body) =>
      raise HttpError(
        status=code,
        body~,
        detail=progress.failure_message(self, HttpStatusError(code, body)),
      )
    error => fail(progress.failure_message(self, error))
  }
}
