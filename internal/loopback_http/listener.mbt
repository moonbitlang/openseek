///|
/// Listen on the IPv4 loopback assigned by the host for local tool callbacks.
pub fn callback_address() -> @socket.Addr raise {
  let host = @env.get_env_var("OPENSEEK_LOOPBACK_IP").unwrap_or("127.0.0.1")
  let address = @socket.Addr::parse("\{host}:0")
  guard address.ip is Ipv4(ip) && ip >> 24 == 127 else {
    fail("OPENSEEK_LOOPBACK_IP must be an IPv4 loopback address")
  }
  address
}
