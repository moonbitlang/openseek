///|
priv struct Snapshot {
  market : Array[@protocol.MarketSkill]
  error : String?
}

///|
struct Catalog {
  lock : @async.Mutex
  fetch : async () -> Array[@protocol.MarketSkill]
  mut snapshot : Snapshot?
}

///|
pub fn Catalog::Catalog(
  fetch~ : async () -> Array[@protocol.MarketSkill] = fetch_catalog,
) -> Catalog {
  { lock: Mutex(), fetch, snapshot: None, }
}

///|
async fn fetch_catalog() -> Array[@protocol.MarketSkill] {
  @skill_library.fetch_catalog().map(skill => {
    name: skill.name,
    module_name: skill.module_name,
    version: skill.version,
    description: skill.description,
    author: skill.author,
    repository: skill.repository.unwrap_or(""),
  })
}

///|
/// Install commits run under the library lock and never wait for a refresh.
fn Catalog::market(self : Catalog) -> Array[@protocol.MarketSkill] {
  match self.snapshot {
    Some(snapshot) => snapshot.market
    None => []
  }
}

///|
async fn Catalog::load(self : Catalog, refresh~ : Bool) -> Snapshot {
  let before = self.snapshot
  self.lock.acquire()
  defer self.lock.release()
  // A completed attempt, even a failed one, satisfies overlapping refreshes.
  if self.snapshot is Some(current) &&
    (!refresh || !physical_equal(before, self.snapshot)) {
    return current
  }
  let snapshot : Snapshot = try
    @async.with_timeout_opt(15_000, self.fetch)
  catch {
    error if @async.is_being_cancelled() => raise error
    error => { market: self.market(), error: Some("\{error}"), }
  } noraise {
    Some(market) => { market, error: None, }
    None =>
      { market: self.market(), error: Some("Skill catalog request timed out"), }
  }
  self.snapshot = Some(snapshot)
  snapshot
}
