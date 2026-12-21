///|
/// Map a local checkout root to its durable metadata directory. The directory
/// can be outside the checkout. Writers must replace the entire file atomically
/// and leave the old file in place on failure or cancellation.
pub(all) struct Registry {
  metadata_dir : (@pathx.Absolute) -> @pathx.Absolute
  write_text_atomic : async (String, String) -> Unit
}

///|
pub(all) struct CheckoutSettings {
  checkout_submodules : Bool
  submodule_checkout_timeout_seconds : Int32
}

///|
/// The host owns workspace registration, session records and running engines.
/// Share the placement lock with workspace detachment and session moves.
/// `record_exists` checks the live record in the specified project only.
/// Raise on a failed lookup so the checkout remains in place.
pub(all) struct Host {
  registry : Registry
  lifecycle_lock : @async.Mutex
  registered_dir : async (@pathx.Absolute) -> @pathx.Absolute?
  registered : async () -> Array[@pathx.Absolute]
  settings : async (@pathx.Absolute) -> CheckoutSettings
  workspace_of : async (String) -> @pathx.Absolute?
  ensure_not_archived : async (String) -> Unit
  has_history : async (String) -> Bool
  session_is_live : (String) -> Bool
  session_is_moving : (String) -> Bool
  record_exists : async (@pathx.Absolute, String) -> Bool
  drain_sessions : async (Array[String]) -> Unit
}
