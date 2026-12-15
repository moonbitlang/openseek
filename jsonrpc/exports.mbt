// Deliberate exports with no in-repo production consumer (see
// shrink_package.md): test seams, round-trip/protocol surface, and
// future-proof API kept on purpose. Each entry documents its reason.

///|
/// Whether the client has closed. A closed client never answers again — every
/// later request fails fast with `Closed` — so a pool holding one should discard
/// it and connect afresh.
pub fn Client::is_closed(self : Client) -> Bool {
  self.closed
}

///|
/// The method name for this notification.
pub fn Notification::method_name(self : Notification) -> String {
  self.method_
}

///|
/// The notification parameters, or JSON null when the peer omitted `params`.
pub fn Notification::params(self : Notification) -> Json {
  self.params
}

///|
/// The peer method name for this request.
pub fn Request::method_name(self : Request) -> String {
  self.method_
}

///|
/// The exact JSON-RPC id to carry as an opaque correlation value in a host UI.
/// Answer the original `Request`; do not construct a reply from this value.
pub fn Request::id(self : Request) -> Json {
  self.id
}

///|
/// The peer parameters, or JSON null when the request omitted `params`.
pub fn Request::params(self : Request) -> Json {
  self.params
}
