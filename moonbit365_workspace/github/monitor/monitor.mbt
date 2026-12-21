///|
pub(all) struct Ticket {
  url : String
  id : Int64
}

///|
#derive(Eq)
pub enum Outcome {
  Failed
  Passed
}

///|
pub struct Notice {
  ticket : Ticket
  head : String
  outcome : Outcome
}

///|
/// The monitor for one session. The host supplies monotonic milliseconds and
/// executes queries and deliveries. Tickets distinguish work from a removed
/// subscription or a previous poll.
struct Monitor {
  watches : Map[String, Watch]
  mut serial : Int64
}

///|
priv struct Watch {
  mut next_at : Int64
  mut query : Int64?
  mut delivery : Int64?
  mut round : Int64
  mut queued : (Int64, @github.PullRequestCheckSnapshot)?
  mut head : String?
  mut green : (Int64, Array[String])?
  mut reported : Outcome?
}

///|
pub fn Monitor::Monitor() -> Monitor {
  { watches: {}, serial: 0L, }
}

///|
fn Monitor::ticket(self : Monitor, url : String) -> Ticket {
  self.serial += 1
  { url, id: self.serial, }
}

///|
/// Replace subscriptions from the committed PR URLs, retaining live watches.
pub fn Monitor::set_urls(self : Monitor, urls : Array[String]) -> Unit {
  let keep = Set::from_array(
    urls.filter_map(@github.canonical_pull_request_url),
  )
  for url in self.watches.keys().collect() {
    if !keep.contains(url) {
      self.watches.remove(url)
    }
  }
  for url in keep {
    ignore(
      self.watches.get_or_init(url, () => {
        next_at: 0L,
        query: None,
        delivery: None,
        round: 0L,
        queued: None,
        head: None,
        green: None,
        reported: None,
      }),
    )
  }
}

///|
/// Milliseconds until the next query, or None while waiting for host input.
pub fn Monitor::delay(self : Monitor, now : Int64) -> Int64? {
  let mut next : Int64? = None
  for _, watch in self.watches {
    if watch.query is None &&
      (next is None || (next is Some(t) && watch.next_at < t)) {
      next = Some(watch.next_at)
    }
  }
  next.map(t => (t - now).max(0L))
}

///|
pub fn Monitor::due(self : Monitor, now : Int64) -> Array[Ticket] {
  let queries = []
  for url, watch in self.watches {
    if watch.query is None && watch.next_at <= now {
      let ticket = self.ticket(url)
      watch.query = Some(ticket.id)
      watch.round += 1
      queries.push(ticket)
    }
  }
  queries
}

///|
/// Apply a completed query. A pending delivery coalesces later samples for
/// this PR only. A skipped round cannot count toward two consecutive greens.
pub fn Monitor::record(
  self : Monitor,
  query : Ticket,
  snapshot : @github.PullRequestCheckSnapshot,
  now : Int64,
) -> Notice? {
  guard self.watches.get(query.url) is Some(watch) &&
    watch.query == Some(query.id) else {
    return None
  }
  if snapshot is ChecksClosed {
    self.watches.remove(query.url)
    return None
  }
  watch.query = None
  watch.next_at = now +
    (if snapshot is ChecksUnavailable(_) { 60000L } else { 15000L })
  if watch.delivery is Some(_) {
    watch.queued = Some((watch.round, snapshot))
    return None
  }
  self.observe(query.url, watch, watch.round, snapshot)
}

///|
fn Monitor::observe(
  self : Monitor,
  url : String,
  watch : Watch,
  round : Int64,
  snapshot : @github.PullRequestCheckSnapshot,
) -> Notice? {
  guard snapshot is ChecksOpen(head~, checks~) else {
    watch.green = None
    return None
  }
  if watch.head != Some(head) {
    watch.head = Some(head)
    watch.green = None
    watch.reported = None
  }
  let outcome : Outcome = match checks {
    ChecksFailed => {
      watch.green = None
      Failed
    }
    ChecksWaiting(retrying~) => {
      watch.green = None
      if retrying {
        watch.reported = None
      }
      return None
    }
    ChecksPassed(checks) => {
      let settled = watch.green == Some((round - 1L, checks))
      watch.green = Some((round, checks))
      guard settled else { return None }
      Passed
    }
  }
  guard watch.reported != Some(outcome) else { return None }
  let ticket = self.ticket(url)
  watch.reported = Some(outcome)
  watch.delivery = Some(ticket.id)
  Some({ ticket, head, outcome, })
}

///|
pub fn Monitor::is_pending(self : Monitor, delivery : Ticket) -> Bool {
  self.watches.get(delivery.url) is Some(watch) &&
  watch.delivery == Some(delivery.id)
}

///|
/// Settle one delivery and return any newly reportable sample for its PR.
pub fn Monitor::settle(self : Monitor, delivery : Ticket) -> Notice? {
  guard self.watches.get(delivery.url) is Some(watch) &&
    watch.delivery == Some(delivery.id) else {
    return None
  }
  watch.delivery = None
  guard watch.queued is Some((round, sample)) else { return None }
  watch.queued = None
  self.observe(delivery.url, watch, round, sample)
}

///|
pub fn Monitor::is_empty(self : Monitor) -> Bool {
  self.watches.is_empty()
}
