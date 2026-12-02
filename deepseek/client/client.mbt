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
pub extend ImageRequestError with Debug::{to_repr}

///|
impl Show for ImageRequestError with fn output(_self, logger) {
  logger.write_string("images require a DeepSeek image-capable endpoint")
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
  supports_image_route(self.model, self.api_url)
}

///|
type API_KEY = String

///|
/// HTTP client for the DeepSeek chat completions API.
#derive(Debug(ignore=API_KEY))
pub struct Client {
  priv api_key : API_KEY
  model : @deepseek.Model
  api_url : String
  thinking : @deepseek.ThinkingMode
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
/// Transient failures — transport errors, rate-limit HTTP 429, and 5xx — are
/// retried up to `retry_attempts` total tries with exponential backoff starting
/// at `retry_backoff_ms` (doubling per retry, capped at 60s). Quota-exhaustion
/// 429 responses (`insufficient_quota` / `insufficient_credits` / spending-cap
/// limits) and other 4xx client errors never retry, and a streaming call never
/// retries once the stream has produced any event — text, tool-call, or usage
/// alike.
///
/// `idle_timeout_ms` bounds how long a streaming request may sit with no
/// progress: it caps both the wait for response headers and the wait between
/// SSE events. A silent stall (a connection the peer accepts then never feeds,
/// which TCP alone will not surface for a long time) trips it, and the stall is
/// converted to the same retryable class as a mid-stream drop — so a stall
/// before any event is retried on a fresh connection, while one after output
/// bails to a clean failure rather than duplicating a half-consumed completion.
/// The bound is measured per read — the header line, then each SSE event line —
/// so it resets on every event, not on every byte: a stream that keeps
/// delivering events never trips it. (The clock therefore covers one whole line;
/// with real DeepSeek deltas, which are small and sub-second apart, a single
/// line never approaches the default anyway.) Pass `0` (or less) to disable.
/// Defaults to 120s; it applies to the streaming path only (the mode the agent
/// and TUI use).
pub fn Client::Client(
  api_key~ : String,
  model~ : @deepseek.Model = default_model,
  api_url~ : String = default_api_url_for_model(model),
  thinking~ : @deepseek.ThinkingMode = No,
  retry_attempts~ : Int32 = 5,
  retry_backoff_ms~ : Int32 = 500,
  idle_timeout_ms~ : Int32 = 120_000,
  telemetry_headers~ : Map[@http.CaseInsensitiveString, String] = Map([]),
) -> Client {
  {
    api_key,
    model,
    api_url,
    thinking,
    retry_attempts,
    retry_backoff_ms,
    idle_timeout_ms,
    telemetry_headers,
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
/// every fragment it received from a failed attempt, which lets a socket
/// error, EOF before `[DONE]`, or idle timeout reopen the same request.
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
/// Whether an HTTP 429 body reports quota or credit exhaustion rather than a
/// transient rate limit. Retrying these responses immediately wastes backoff
/// time without changing the outcome.
fn is_non_retryable_quota_error(body : String) -> Bool {
  let parsed = @json.parse(body) catch { _ => return false }
  guard parsed is { "error": Object(fields), .. } else { return false }
  let is_quota_marker = fn(value : Json?) -> Bool {
    match value {
      Some(String(s)) =>
        match s.trim().to_lower() {
          "insufficient_quota"
          | "insufficient_credits"
          | "five_hour_limit_reached"
          | "weekly_limit_reached"
          | "monthly_limit_reached"
          | "total_limit_reached" => true
          _ => false
        }
      _ => false
    }
  }
  is_quota_marker(fields.get("type")) || is_quota_marker(fields.get("code"))
}

///|
/// Whether an HTTP status and body are worth retrying: transient rate-limit
/// 429s or server-side 5xx failures. Quota-exhaustion 429s and other 4xx are
/// caller/account errors that an automatic retry cannot fix.
fn retryable_http_error(code : Int32, body : String) -> Bool {
  if code == 429 {
    !is_non_retryable_quota_error(body)
  } else {
    code >= 500 && code < 600
  }
}

///|
/// Internal chat failure variants tracked across retries. Retryability of
/// `HttpStatusError` is decided in `with_retries` via `retryable_http_error`.
priv suberror RetryableApiError {
  HttpStatusError(Int32, String)
  IdleTimeout(String, Int32)
  StreamEnded
  StreamTransport(Error)
}

///|
/// Failures where the connection died mid-stream. These are the only errors an
/// opted-in stream handler may retry after output has started; malformed SSE
/// and delta-callback errors are plain `Failure` values and stay final.
fn is_stream_interruption(error : Error) -> Bool {
  error is (IdleTimeout(_, _) | StreamEnded | StreamTransport(_))
}

///|
/// Ceiling on a single backoff sleep. The doubling sequence from
/// `retry_backoff_ms` stops growing here — but this bounds each sleep, not
/// their sum, which stays a geometric series: raising `retry_attempts` buys
/// tries at superlinear wall-clock cost (from 500ms, 5 tries sleep 7.5s and
/// 10 sleep 183.5s).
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
      initial=self.retry_backoff_ms,
      factor=2.0,
      maximum=max_backoff_ms,
    ),
    max_retry=self.retry_attempts - 1,
    fatal_error=error => {
      let stopped = bail(error)
      let fatal = stopped ||
        (match error {
          HttpStatusError(code, body) => !retryable_http_error(code, body)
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
/// Sends typed chat messages to DeepSeek and decodes the response.
///
/// Pass `tools` to enable native DeepSeek function tool calls. Pass
/// `response_format=JsonObject` only when the assistant content itself should
/// be constrained to a JSON object. Pass `stream=StreamHandler(...)` to send
/// the request in SSE streaming mode while still receiving the accumulated
/// response as the return value. `max_tokens` optionally caps generated tokens
/// for auxiliary requests; omitted requests retain the provider default.
/// Non-2xx HTTP responses raise `HttpError`. Streaming failures include
/// request progress in the Failure message after retries stop. Cancellation
/// propagates unchanged.
pub async fn Client::chat(
  self : Client,
  messages : Array[@deepseek.ChatMessage],
  tools~ : Array[@deepseek.ToolDefinition] = [],
  response_format? : @deepseek.ResponseFormat,
  max_tokens? : Int32,
  stream? : StreamHandler,
) -> @deepseek.ChatResponse {
  if max_tokens is Some(limit) && limit <= 0 {
    fail("max_tokens must be positive")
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
  try {
    match stream {
      None => self.with_retries(() => self.chat_attempt(body), _ => false)
      Some(stream) => {
        let progress = RequestProgress()
        self.with_retries(
          () => {
            progress.begin_attempt()
            self.chat_stream_attempt(body, progress, stream)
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
              detail=progress.failure_message(self, HttpStatusError(code, body)),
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
        detail="DeepSeek API error \{code}: \{body}",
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
  headers["Authorization"] = "Bearer \{self.api_key}"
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
  body : Json,
) -> @deepseek.ChatResponse {
  let (resp, data) = @http.post(
    self.api_url,
    body,
    headers=self.request_headers(stream=false),
  )
  let text = data.text()
  guard resp.code >= 200 && resp.code < 300 else {
    raise HttpStatusError(resp.code, text)
  }
  // A 2xx body that fails to parse or decode is a final verdict, not a
  // transport error: the completion already ran (and billed), so retrying
  // would duplicate it for the same bad payload.
  let json = @json.parse(text) catch {
    error => fail("DeepSeek response is not JSON: \{error}; body: \{text}")
  }
  @json.from_json(json) catch {
    error => fail("DeepSeek response decode error: \{error}; body: \{text}")
  }
}

///|
async fn Client::chat_stream_attempt(
  self : Client,
  body : Json,
  progress : RequestProgress,
  stream : StreamHandler,
) -> @deepseek.ChatResponse {
  let client = @http.post_stream(
    self.api_url,
    headers=self.request_headers(stream=true),
  )
  defer client.close()
  progress.phase = WriteRequest
  client.write(body.stringify())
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
    raise HttpStatusError(resp.code, text)
  }
  // The stream reader finalizes malformed SSE payloads at its parse site
  // (see decode_sse_data in stream.mbt), so a mid-stream transport error
  // reaches the retry loop with its own type and the delivered-event bail
  // decides whether retrying is allowed.
  read_chat_stream(
    client,
    progress,
    idle_timeout_ms=self.idle_timeout_ms,
    on_content_delta=stream.on_content_delta,
    on_reasoning_delta=stream.on_reasoning_delta,
  )
}
