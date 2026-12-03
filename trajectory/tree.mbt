///|
/// Attach one child session's turns to the parent span that spawned it.
///
/// Ownership is already resolved before mounting (via tool-result BFS or
/// legacy `<parent>-sr-N` naming), which tells which session owns the child
/// but not necessarily which *step* did the spawning. Exact `tool_result`
/// mounts name the step directly; otherwise it is recovered from time, and
/// children predating every parent turn fall back to the root run span.
fn mount_child(run : RunBuilder, child : ChildMount) -> Unit {
  // The spawning tool's own result names the child session, so the exact step
  // is known; only a child the log never named falls back to the time window.
  // Whichever decided it is written on the child's first turn, so a reader can
  // tell an exact mount from an inferred one.
  let (mount, how) = match run.child_mounts.get(child.session_id) {
    Some(span_id) => (span_id, "tool_result")
    None =>
      match find_mount_span(run.spans, child) {
        Some(span_id) => (span_id, "time_window")
        None => (run_span_id(run.root_session_id), "run_span")
      }
  }
  let (del_role, del_task) = run.child_delegations
    .get(child.session_id)
    .unwrap_or((None, None))
  let mount_desc = mount_span_description(run.spans, mount)
  let child_prompt = first_meaningful_child_prompt(run.spans, child.session_id)
  let resolved_task = match del_task {
    Some(_) => del_task
    None =>
      match child_prompt {
        Some(_) => child_prompt
        None => mount_desc
      }
  }
  let mut resolved_title : String? = None
  for i in 0..<run.sessions.length() {
    let session = run.sessions[i]
    if session.session_id == child.session_id {
      let title = if !session.title.has_prefix("sub-run ") &&
        !session.title.trim().is_empty() {
        session.title
      } else {
        match (del_role, resolved_task) {
          (Some(role), Some(task)) => lane_title("\{role} · \{task}")
          (None, Some(task)) => lane_title(task)
          (Some(role), None) => lane_title(role)
          (None, None) => session.title
        }
      }
      resolved_title = Some(title)
      if title != session.title {
        run.sessions[i] = { ..session, title, }
      }
      break
    }
  }
  for i in 0..<run.spans.length() {
    let span = run.spans[i]
    if span.session_id == child.session_id &&
      span.kind is Turn &&
      span.parent_id is None {
      let metadata = span.metadata.copy()
      metadata["mount"] = Json(how)
      if del_role is Some(role) {
        metadata["role"] = Json(role)
      }
      if resolved_task is Some(task) {
        metadata["task"] = Json(excerpt(task, 240))
      }
      let title = resolved_title.unwrap_or(span.title)
      run.spans[i] = { ..span, parent_id: Some(mount), title, metadata, }
    }
  }
}

///|
fn is_boilerplate_prompt(prompt : String) -> Bool {
  let trimmed = prompt.trim()
  trimmed.is_empty() ||
  trimmed == "A tool asked for permission." ||
  trimmed.has_prefix("A tool asked for permission")
}

///|
fn first_meaningful_child_prompt(
  spans : Array[TrajectorySpan],
  session_id : String,
) -> String? {
  for span in spans {
    if span.session_id == session_id && span.kind is Turn {
      if span.metadata.get("prompt") is Some(String(prompt)) &&
        !is_boilerplate_prompt(prompt) {
        return Some(prompt)
      }
    }
  }
  None
}

///|
fn mount_span_description(
  spans : Array[TrajectorySpan],
  mount_id : String,
) -> String? {
  for span in spans {
    if span.id == mount_id &&
      (
        span.kind is ToolExec ||
        span.kind is WorkflowScript ||
        span.kind is PtcToolCall
      ) {
      match span.label.split_once(": ") {
        Some((_, desc)) => {
          let trimmed = desc.trim().to_owned()
          if !trimmed.is_empty() {
            return Some(trimmed)
          }
        }
        None => ()
      }
      return None
    }
  }
  None
}

///|
/// The id of the run span every root-session turn hangs under.
fn run_span_id(root_session_id : String) -> String {
  "\{root_session_id}:run"
}

///|
/// Whether a parent span can plausibly spawn a child session when `data.session`
/// was not recorded. Delegation and orchestration tools are preferred over
/// ordinary leaf tools so a concurrent `read_file` does not steal the mount.
fn is_delegation_span(span : TrajectorySpan) -> Bool {
  span.kind is WorkflowScript ||
  span.kind is JobWait ||
  span.label == "subagent" ||
  span.label.has_prefix("subagent:")
}

///|
/// Find the parent span a child session was spawned from.
fn find_mount_span(
  spans : Array[TrajectorySpan],
  child : ChildMount,
) -> String? {
  let mut best_delegation : TrajectorySpan? = None
  let mut best_other : TrajectorySpan? = None
  for span in spans {
    if span.session_id != child.parent_session_id {
      continue
    }
    let nests_work = match span.kind {
      ToolExec | WorkflowScript | JobWait => true
      _ => false
    }
    if !nests_work {
      continue
    }
    if span.started_at_ms > child.started_at_ms + MountSlackMs {
      continue
    }
    match span.ended_at_ms {
      Some(end) => if end + MountSlackMs < child.started_at_ms { continue }
      None => ()
    }
    if is_delegation_span(span) {
      let better = match best_delegation {
        None => true
        Some(current) => span.started_at_ms >= current.started_at_ms
      }
      if better {
        best_delegation = Some(span)
      }
    } else {
      let better = match best_other {
        None => true
        Some(current) => span.started_at_ms >= current.started_at_ms
      }
      if better {
        best_other = Some(span)
      }
    }
  }
  let tool = match best_delegation {
    Some(span) => Some(span.id)
    None =>
      match best_other {
        Some(span) => Some(span.id)
        None => None
      }
  }
  if tool is Some(_) {
    return tool
  }
  // No wrapping call: fall back to the parent turn that was open at that
  // moment. When no turn covers the child (for example an earlier-engine
  // worker surfaced through `recovered[]`), let `mount_child` attach it to
  // the run root rather than mis-filing it under the final turn.
  let mut covering : TrajectorySpan? = None
  for span in spans {
    if span.session_id != child.parent_session_id || !(span.kind is Turn) {
      continue
    }
    let ends_after = match span.ended_at_ms {
      Some(end) => end + MountSlackMs >= child.started_at_ms
      None => true
    }
    if span.started_at_ms <= child.started_at_ms + MountSlackMs && ends_after {
      covering = Some(span)
    }
  }
  covering.map(span => span.id)
}

///|
/// Put the spans in rendering order and assign nesting depth.
///
/// The run span leads; below it every span follows its parent and is followed
/// by its own children, siblings oldest first. Depth is read off the tree
/// rather than trusted from the builder, so a re-parented child (mounted under
/// a later-found call) still indents correctly.
fn order_spans(spans : Array[TrajectorySpan]) -> Array[TrajectorySpan] {
  let children : Map[String, Array[Int32]] = Map([])
  let roots : Array[Int32] = []
  for i in 0..<spans.length() {
    let parent = spans[i].parent_id
    match parent {
      Some(id) => {
        let bucket = match children.get(id) {
          Some(bucket) => bucket
          None => {
            let fresh : Array[Int32] = []
            children[id] = fresh
            fresh
          }
        }
        bucket.push(i)
      }
      None => roots.push(i)
    }
  }
  let out : Array[TrajectorySpan] = []
  let visited : Array[Bool] = []
  for _ in 0..<spans.length() {
    visited.push(false)
  }
  fn walk(
    spans : Array[TrajectorySpan],
    children : Map[String, Array[Int32]],
    index : Int32,
    depth : Int32,
    out : Array[TrajectorySpan],
    visited : Array[Bool],
  ) -> Unit {
    if visited[index] {
      return
    }
    visited[index] = true
    let span = spans[index]
    out.push({ ..span, depth, })
    match children.get(span.id) {
      Some(bucket) =>
        for child in bucket {
          walk(spans, children, child, depth + 1, out, visited)
        }
      None => ()
    }
  }
  for root in roots {
    walk(spans, children, root, 0, out, visited)
  }
  // A parent id naming a span that is not in this array (a mount that found
  // nothing) leaves spans unreachable; they still belong on the timeline.
  for i in 0..<spans.length() {
    if !visited[i] {
      walk(spans, children, i, 1, out, visited)
    }
  }
  out
}

///|
/// The longest single step of the run, and the chain it hangs from.
///
/// At each level the child covering the most time wins, which is the branch a
/// reader should look at first when asking "what did this run actually spend
/// its time on". The number is the widest step met on that chain: a session or
/// a turn span is its children's subtotal, not a step. Containment makes the
/// widest step on the heaviest branch the widest step of the run, and summing
/// the nested envelopes instead would count one wall-clock stretch twice.
///
/// A dependency-weighted path would need a causal graph the log does not carry.
fn critical_path_of(
  spans : Array[TrajectorySpan],
  now_ms : Int64,
) -> (Array[String], Int64) {
  let by_parent : Map[String, Array[TrajectorySpan]] = Map([])
  let mut root : TrajectorySpan? = None
  for span in spans {
    match span.parent_id {
      Some(parent) => {
        let bucket = match by_parent.get(parent) {
          Some(bucket) => bucket
          None => {
            let fresh : Array[TrajectorySpan] = []
            by_parent[parent] = fresh
            fresh
          }
        }
        bucket.push(span)
      }
      None => if span.kind is Run { root = Some(span) }
    }
  }
  let (total, path) = match root {
    Some(span) => {
      let (widest, rev_chain) = widest_step_in(by_parent, span, now_ms)
      let forward : Array[String] = []
      let mut i = rev_chain.length()
      while i > 0 {
        i -= 1
        forward.push(rev_chain[i])
      }
      if widest < 0L {
        (0L, forward)
      } else {
        (widest, forward)
      }
    }
    None => (0L, [])
  }
  let by_id : Map[String, TrajectorySpan] = Map([])
  let jobs_by_key : Map[(String, String), Array[TrajectorySpan]] = Map([])
  for span in spans {
    by_id[span.id] = span
    if span.kind is BackgroundJob && span.job_id is Some(jid) {
      let key = (span.session_id, jid)
      match jobs_by_key.get(key) {
        Some(bucket) => bucket.push(span)
        None => jobs_by_key[key] = [span]
      }
    }
  }
  let chain : Array[String] = []
  for id in path {
    if by_id.get(id) is Some(span) && span.kind is JobWait {
      let mut blocking_job : TrajectorySpan? = None
      let mut best_dur = -1L
      for jid in span.job_ids {
        if jobs_by_key.get((span.session_id, jid)) is Some(candidates) {
          for job in candidates {
            if job.ended_at_ms is Some(_) &&
              job.metadata.get("slack_ms") is Some(Number(0.0, ..)) {
              let dur = job.duration_ms(now_ms)
              if dur > best_dur {
                best_dur = dur
                blocking_job = Some(job)
              }
            }
          }
        }
      }
      if blocking_job is Some(job) && !chain.contains(job.id) {
        chain.push(job.id)
      }
    }
    chain.push(id)
  }
  (chain, total)
}

///|
/// Whether a child's duration is directly observed (closed, or an actively
/// running non-background step up to `now_ms`). An unwaited background job
/// stays open after the run stops, so it is excluded from live weighting.
fn has_observed_duration(span : TrajectorySpan) -> Bool {
  if span.kind is Milestone {
    return false
  }
  span.ended_at_ms is Some(_) || !(span.kind is BackgroundJob)
}

///|
/// Return `(widest_duration_ms, reverse_chain)` for the longest measured
/// non-container step anywhere inside `span`'s subtree (`-1L` when no measured
/// step exists below a `Run`/`Turn` envelope). Searching every branch prevents
/// a wide envelope of many short steps from masking a longer sibling step.
fn widest_step_in(
  by_parent : Map[String, Array[TrajectorySpan]],
  span : TrajectorySpan,
  now_ms : Int64,
) -> (Int64, Array[String]) {
  let children = by_parent.get(span.id).unwrap_or([])
  let is_container = span.kind is (Run | Turn)
  let own_measured = !is_container && has_observed_duration(span)
  let mut best_dur = if own_measured { span.duration_ms(now_ms) } else { -1L }
  let mut best_chain : Array[String] = if own_measured { [span.id] } else { [] }
  for child in children {
    let (child_dur, child_chain) = widest_step_in(by_parent, child, now_ms)
    if child_dur > best_dur {
      best_dur = child_dur
      best_chain = child_chain
      if !best_chain.contains(span.id) {
        best_chain.push(span.id)
      }
    }
  }
  if best_chain.is_empty() {
    (best_dur, [span.id])
  } else {
    (best_dur, best_chain)
  }
}
