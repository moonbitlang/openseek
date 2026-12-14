///|
/// Constant empty HTML node (`@rabbita.Val::constant(@html.nothing)`).
pub let nothing : @rabbita.Val[@html.Html] = @rabbita.Val::constant(
  @html.nothing,
)

///|
/// Conditionally mount a disposable reactive subtree when `when` is `true`, or
/// `fallback` (defaulting to `nothing`) when `false`.
pub fn show(
  when~ : @rabbita.Val[Bool],
  fallback? : () -> @rabbita.Val[@html.Html],
  children~ : () -> @rabbita.Val[@html.Html],
) -> @rabbita.Val[@html.Html] {
  when.switch_by(
    visible => {
      if visible {
        children()
      } else {
        match fallback {
          Some(f) => f()
          None => nothing
        }
      }
    },
    by=v => if v { "1" } else { "0" },
  )
}

///|
/// Conditionally mount a disposable reactive subtree when `value` is `Some(v)`,
/// projecting the inner `T` incrementally as `@rabbita.Val[T]`.
///
/// - When `by` is omitted, the subtree stays mounted across `Some -> Some`
///   updates and only unmounts on `None`.
/// - When `by` is provided, changing keys resets the subtree's local state.
pub fn[T : Eq] show_some(
  value~ : @rabbita.Val[T?],
  by? : (T) -> String,
  fallback? : () -> @rabbita.Val[@html.Html],
  children~ : (@rabbita.Val[T]) -> @rabbita.Val[@html.Html],
) -> @rabbita.Val[@html.Html] {
  value.switch_by(
    init => {
      match init {
        None =>
          match fallback {
            Some(f) => f()
            None => nothing
          }
        Some(init_v) => {
          let init_key = by.map(f => f(init_v))
          let last : Ref[T] = Ref(init_v)
          let cur = value.map(opt => {
            match opt {
              Some(v) =>
                match (by, init_key) {
                  (Some(f), Some(k)) if f(v) != k => last.val
                  _ => {
                    last.val = v
                    v
                  }
                }
              None => last.val
            }
          })
          children(cur)
        }
      }
    },
    by=opt => {
      match opt {
        None => "0"
        Some(v) =>
          match by {
            Some(f) => "1:" + f(v)
            None => "1"
          }
      }
    },
  )
}

///|
/// Reset a reactive subtree's lifecycle whenever the key `by` changes.
pub fn[C : Eq] keyed(
  by~ : @rabbita.Val[String],
  children~ : () -> @rabbita.Val[C],
) -> @rabbita.Val[C] {
  by.switch_by(_ => children(), by=k => k)
}

///|
/// Switch between disposable reactive subtrees keyed by `by(value)`, passing
/// both the initial tag snapshot and a tag-constrained incremental `@rabbita.Val[E]`
/// that stays fresh across same-tag payload updates.
pub fn[E : Eq, C : Eq] switch(
  value~ : @rabbita.Val[E],
  by~ : (E) -> String,
  children~ : (E, @rabbita.Val[E]) -> @rabbita.Val[C],
) -> @rabbita.Val[C] {
  value.switch_by(
    init => {
      let init_key = by(init)
      let last : Ref[E] = Ref(init)
      let cur = value.map(v => {
        if by(v) == init_key {
          last.val = v
          v
        } else {
          last.val
        }
      })
      children(init, cur)
    },
    by~,
  )
}

///|
/// Versioned wrapper around `@sub.Sub` implementing `Eq` so reactive
/// subscriptions can flow through `@rabbita.Val[Sub]` and `with_sub`.
struct Sub {
  rev : Int32
  inner : @sub.Sub
}

///|
pub impl Eq for Sub with fn equal(self, other) {
  self.rev == other.rev
}

///|
let next_sub_rev : Ref[Int32] = Ref(0)

///|
/// Empty reactive subscription with fixed revision `0` (so `sub_none -> sub_none`
/// cuts off cleanly without rebuilding the underlying subscription node).
pub let sub_none : Sub = { rev: 0, inner: @sub.none, }

///|
/// Wrap a `@sub.Sub` with a fresh revision token for `with_sub`.
///
/// Use `sub_none` instead of `sub(@sub.none)` for empty branches so consecutive
/// inactive states stay equal.
pub fn sub(s : @sub.Sub) -> Sub {
  next_sub_rev.val += 1
  { rev: next_sub_rev.val, inner: s, }
}

///|
/// Attach a reactive `@rabbita.Val[Sub]` to `view` so the subscription stays
/// active while `view` is mounted, refreshes whenever `sub` changes, and
/// unloads automatically when the enclosing scope is disposed.
pub fn[V : Eq] with_sub(
  sub : @rabbita.Val[Sub],
  view : @rabbita.Val[V],
) -> @rabbita.Val[V] {
  let sub_node : @rabbita.Val[Unit] = sub.switch_by(
    entry => {
      if entry.rev == 0 {
        @rabbita.Val::constant(())
      } else {
        let (unit, _) = @rabbita.create_state(
          (),
          update=(m, _ : Unit, _) => (m, @cmd.none),
          subscriptions=(_, _) => entry.inner,
        )
        unit
      }
    },
    by=entry => entry.rev.to_string(),
  )
  view.map2(sub_node, (v, _) => v)
}

///|
/// Attach multiple independent reactive subscriptions to `view`.
///
/// Each subscription is attached via its own `with_sub` node so refreshing one
/// subscription does not tear down unrelated siblings.
pub fn[V : Eq] with_subs(
  subs : Array[@rabbita.Val[Sub]],
  view : @rabbita.Val[V],
) -> @rabbita.Val[V] {
  let mut acc = view
  for s in subs {
    acc = with_sub(s, acc)
  }
  acc
}

///|
let next_memo_version : Ref[Int32] = Ref(0)

///|
/// Wrap a reactive HTML value in `@html.memo_by` keyed by a globally unique
/// render version so Rabbita's VDOM diff skips unchanged subtrees in O(1),
/// even across unkeyed sibling swaps.
pub fn memo_html(view : @rabbita.Val[@html.Html]) -> @rabbita.Val[@html.Html] {
  view.map(html => {
    next_memo_version.val += 1
    let version = next_memo_version.val
    @html.memo_by(html, node => node, by=_ => version)
  })
}
