///|
async test "overlapping reads and refreshes share attempts, including failures" {
  let widget : @protocol.MarketSkill = {
    name: "widget",
    module_name: "acme/widget",
    version: "1.0.0",
    description: "",
    author: "acme",
    repository: "",
  }
  let replies : Array[Array[@protocol.MarketSkill]?] = [
    Some([]),
    None,
    Some([widget]),
  ]
  let catalog = Catalog(fetch=() => {
    @async.pause()
    match replies.pop() {
      Some(Some(rows)) => rows
      Some(None) => raise Failure("offline")
      None => fail("unexpected catalog fetch")
    }
  })
  for refresh in [false, true] {
    let results = @async.all([
      () => catalog.load(refresh~),
      () => catalog.load(refresh~),
      () => catalog.load(refresh=false),
    ])
    for snapshot in results {
      assert_eq(snapshot.market, [widget])
      assert_eq(snapshot.error is Some(_), refresh)
    }
    let cached = catalog.load(refresh=false)
    assert_eq(cached.market, [widget])
    assert_eq(cached.error is Some(_), refresh)
  }
  let recovered = catalog.load(refresh=true)
  assert_true(recovered.market.is_empty() && recovered.error is None)
  assert_true(replies.is_empty())
}
