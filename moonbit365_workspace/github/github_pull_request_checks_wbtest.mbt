///|
fn batch_checks_fixture(head : String, has_next_page~ : Bool) -> Json {
  {
    "state": "OPEN",
    "headRefOid": Json(head),
    "commits": {
      "nodes": [
        {
          "commit": {
            "oid": Json(head),
            "statusCheckRollup": {
              "contexts": {
                "pageInfo": { "hasNextPage": Json(has_next_page) },
                "nodes": [],
              },
            },
          },
        },
      ],
    },
  }
}

///|
async test "a complete check rollup needs no further request" {
  let head = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
  let pr = batch_checks_fixture(head, has_next_page=false)
  let snapshot = decode_pull_request_check_snapshot(pr, () => {
    fail("unexpected paginated lookup")
  })
  guard snapshot is ChecksOpen(head=returned, checks~) else {
    fail("expected an open PR")
  }
  assert_eq(returned, head)
  assert_true(checks is ChecksWaiting(retrying=false))
}

///|
async test "a truncated check rollup uses the head and checks from the full lookup" {
  let pr = batch_checks_fixture(
    "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
    has_next_page=true,
  )
  let head = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
  let mut requests = 0
  let snapshot = decode_pull_request_check_snapshot(pr, () => {
    requests = requests + 1
    {
      "state": "OPEN",
      "headRefOid": Json(head),
      "statusCheckRollup": [
        { "__typename": "StatusContext", "state": "FAILURE" },
      ],
    }
  })
  assert_eq(requests, 1)
  guard snapshot is ChecksOpen(head=returned, checks~) else {
    fail("expected an open PR")
  }
  assert_eq(returned, head)
  assert_true(checks is ChecksFailed)
}
