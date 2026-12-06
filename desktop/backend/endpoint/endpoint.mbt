// Type erasure happens here, after a concrete Command[Payload, Reply] has
// been paired with a handler of exactly Payload -> Reply. The retained
// closure speaks JSON, so every transport — the desktop window's Proton
// bridge, remote JSON-RPC, the loopback console — consumes the same endpoint
// list, and this package names no transport. A payload that does not decode
// raises the decoder's own error, which the JSON-RPC transport maps to its
// invalid-params code.

///|
/// A command after its payload and reply types have been safely paired. The
/// generic types remain captured inside `invoke`; users of the registry only
/// need the stable name.
priv enum Invoker {
  Async(async (Json) -> Json)
  Sync((Json) -> Json raise)
}

///|
/// A command every client may issue, invoked by name with a JSON payload.
struct Endpoint {
  name : String
  invoke : Invoker
}

///|
/// Construct an endpoint from an asynchronous operation.
pub fn[Payload : @json.FromJson, Reply : ToJson] Endpoint::Endpoint(
  command : @commands.Command[Payload, Reply],
  handler : async (Payload) -> Reply,
) -> Endpoint {
  {
    name: command.name(),
    invoke: Async(params => {
      let payload : Payload = @json.from_json(params)
      handler(payload).to_json()
    }),
  }
}

///|
/// Construct an endpoint whose native operation does not suspend.
pub fn[Payload : @json.FromJson, Reply : ToJson] Endpoint::sync(
  command : @commands.Command[Payload, Reply],
  handler : (Payload) -> Reply raise,
) -> Endpoint {
  {
    name: command.name(),
    invoke: Sync(params => {
      let payload : Payload = @json.from_json(params)
      handler(payload).to_json()
    }),
  }
}

///|
pub fn Endpoint::name(self : Endpoint) -> String {
  self.name
}

///|
pub async fn Endpoint::invoke(self : Endpoint, params : Json) -> Json {
  match self.invoke {
    Async(invoke) => invoke(params)
    Sync(invoke) => invoke(params)
  }
}
