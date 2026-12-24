///|
/// Scope is resolved by session.load, including archive/read leases. Stale
/// metadata is not shown alongside a newer transcript snapshot.
async fn load_prediction(
  root : @pathx.Absolute,
  session : String,
  sequence : Int32,
) -> @wire.PredictionRecord? {
  let store = @store.SessionStore(root.to_string())
  if store.prediction(SessionId(session)) is Some(record) &&
    record.source_sequence == sequence {
    Some(record)
  } else {
    None
  }
}
