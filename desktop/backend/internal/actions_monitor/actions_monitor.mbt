///|
struct ActionsMonitor {
  workspaces : @workspaces.Registry
  changed : @async.Queue[Unit]
  sessions : Map[String, SessionWatch]
}

///|
priv struct SessionWatch {
  monitor : @monitor.Monitor
  deliveries : Map[String, (Ref[@monitor.Ticket], @async.Task[Unit])]
  unavailable : Set[String]
}

///|
pub fn ActionsMonitor::ActionsMonitor(
  workspaces~ : @workspaces.Registry = Registry(),
) -> ActionsMonitor {
  { workspaces, changed: Queue(kind=DiscardOldest(1)), sessions: {}, }
}

///|
pub using @monitor {type Outcome}

///|
pub struct Notice {
  session : String
  url : String
  head : String
  outcome : Outcome
}

///|
pub fn ActionsMonitor::stop_session(
  self : ActionsMonitor,
  session~ : String,
) -> Unit {
  if self.sessions.get(session) is Some(watch) {
    self.sessions.remove(session)
    for _, delivery in watch.deliveries {
      delivery.1.cancel()
    }
    ignore(self.changed.try_put(()) catch { _ => false })
  }
}

///|
pub fn ActionsMonitor::set_artifacts(
  self : ActionsMonitor,
  session~ : String,
  artifacts~ : @protocol.SessionArtifacts,
) -> Unit {
  let urls = artifacts.artifacts.filter_map(a => {
    if a.type_ is PullRequest {
      Some(a.url)
    } else {
      None
    }
  })
  let watch = self.sessions.get_or_init(session, () => {
    monitor: Monitor(),
    deliveries: {},
    unavailable: Set([]),
  })
  watch.monitor.set_urls(urls)
  if watch.monitor.is_empty() {
    self.stop_session(session~)
    return
  }
  for url in watch.deliveries.keys().collect() {
    if watch.deliveries.get(url) is Some((ticket, task)) &&
      !watch.monitor.is_pending(ticket.val) {
      watch.deliveries.remove(url)
      task.cancel()
    }
  }
  let attached = urls.filter_map(@github.canonical_pull_request_url)
  for url in watch.unavailable.iter().collect() {
    if !attached.contains(url) {
      watch.unavailable.remove(url)
    }
  }
  ignore(self.changed.try_put(()) catch { _ => false })
}

///|
pub async fn ActionsMonitor::start(
  self : ActionsMonitor,
  notify~ : async (Notice) -> Unit,
) -> Unit {
  @async.with_task_group(group => {
    for ;; {
      let now = @async.now()
      let urls : Set[String] = Set([])
      let pending = []
      let mut delay : Int64? = None
      for session, watch in self.sessions {
        let queries = watch.monitor.due(now)
        if !queries.is_empty() {
          pending.push((session, watch, queries))
          for query in queries {
            urls.insert(query.url)
          }
        }
        if watch.monitor.delay(now) is Some(t) {
          delay = Some(delay.map_or(t, prev => prev.min(t)))
        }
      }
      if urls.is_empty() {
        match delay {
          Some(ms) =>
            ignore(
              @async.with_timeout_opt(ms.to_int(), () => self.changed.get()),
            )
          None => self.changed.get()
        }
        continue
      }
      let results = @github.pull_request_checks_batch(urls.iter().collect())
      for entry in pending {
        let (session, watch, queries) = entry
        // A different Desktop host may have detached or archived the session
        // while the GitHub query was in flight.
        let saved : Result[Set[String], Error] = try {
          let artifacts = @session_store.list_artifacts(
            session,
            workspaces=self.workspaces,
          )
          Ok(
            Set::from_array(
              artifacts.artifacts.filter_map(a => {
                if a.type_ is PullRequest {
                  @github.canonical_pull_request_url(a.url)
                } else {
                  None
                }
              }),
            ),
          )
        } catch {
          error => Err(error)
        }
        guard self.sessions.get(session) is Some(live) &&
          physical_equal(live, watch) else {
          continue
        }
        for query in queries {
          let url = query.url
          let sample : @github.PullRequestCheckSnapshot = match saved {
            Err(error) => ChecksUnavailable(error.to_string())
            Ok(links) if !links.contains(url) => ChecksClosed
            _ =>
              results
              .get(url)
              .unwrap_or(ChecksUnavailable("GitHub omitted the pull request"))
          }
          if sample is ChecksUnavailable(error) {
            if !watch.unavailable.contains(url) {
              watch.unavailable.insert(url)
              if @xlog.warn() is Some(event) {
                let _ = event
                  ..write_object_begin()
                  ..write_object_field("event", "actions_monitor_unavailable")
                  ..write_object_field("session", session)
                  ..write_object_field("pr", url)
                  ..write_object_field("error", error)
                  ..write_object_end()
              }
            }
          } else {
            watch.unavailable.remove(url)
          }
          if watch.monitor.record(query, sample, @async.now()) is Some(first) {
            let active = Ref(first.ticket)
            let task = group.spawn(no_wait=true, allow_failure=true, () => {
              for current = first; watch.monitor.is_pending(current.ticket); {
                active.val = current.ticket
                notify({
                  session,
                  url,
                  head: current.head,
                  outcome: current.outcome,
                })
                match watch.monitor.settle(current.ticket) {
                  Some(next) => continue next
                  None => break
                }
              }
              if watch.deliveries.get(url) is Some((ticket, _)) &&
                physical_equal(ticket, active) {
                watch.deliveries.remove(url)
              }
            })
            if watch.monitor.is_pending(active.val) {
              watch.deliveries[url] = (active, task)
            }
          }
        }
        if watch.monitor.is_empty() {
          self.stop_session(session~)
        }
      }
    }
  })
}
