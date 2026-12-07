///|
fn State::review_root(self : State) -> @common.Uri? {
  match self.owner {
    Some(@interop.Cloud(account~, session~)) =>
      @resource.cloud_root(@cloud.cloud_origin, account, session)
    _ => self.placement.identity().bind(placement => placement.checkout_root())
  }
}

///|
// Cache the digest of the visible model pair: ordinary composer typing must
// not re-hash complete files. Equality includes both texts, not a hunk index.
let review_context_digest : Ref[(String, String, String)?] = Ref(None)

///|
fn review_source_version(original : String, modified : String) -> String {
  if review_context_digest.val is Some((old, new, version)) &&
    old == original &&
    new == modified {
    return version
  }
  let input = "\{original.length()}:\{original}\{modified}"
  let version = @crypto.bytes_to_hex_string(@crypto.sha256(@utf8.encode(input)))
  review_context_digest.val = Some((original, modified, version))
  version
}

///|
fn State::review_source(
  self : State,
  change : ChangedFile,
) -> @mention_context.ReviewSource? {
  guard self.review_root() is Some(root) &&
    self.docs.get(@resource.join_relative(root, change.path)) is Some(doc) &&
    doc.review is Some(review) &&
    review.selected == change &&
    doc.visible_diff() is Some((original, modified)) else {
    return None
  }
  Some({
    workspace: if self.owner is Some(@interop.Cloud(..)) {
      "."
    } else {
      root.path
    },
    file: change.path.0,
    original_file: change.original_path.map(path => path.0),
    base: self.changes_head,
    version: review_source_version(original, modified),
  })
}

///|
pub fn State::accepts_review_context(
  self : State,
  selection : @mention_context.ReviewChanges,
) -> Bool {
  guard self.review_root() is Some(root) &&
    self.docs.get(
      @resource.join_relative(root, @pathx.Relative(selection.source.file)),
    )
    is Some(doc) &&
    doc.review is Some(review) else {
    return false
  }
  self.review_source(review.selected) == Some(selection.source)
}

///|
fn selected_context_lines(
  text : String,
  ranges : Array[@common.LineRange],
) -> Array[@mention_context.ChangeLine] {
  // An empty TextModel has an anchor line for layout, not source context.
  if text.is_empty() {
    return []
  }
  let lines = text.split("\n").to_array()
  let selected : Array[@mention_context.ChangeLine] = []
  for range in ranges {
    for number in range.start_line_number..<range.end_line_number_exclusive {
      if lines.get(number - 1) is Some(line) {
        selected.push({ number, text: line.to_owned(), })
      }
    }
  }
  selected
}

///|
fn State::review_context_selection(
  self : State,
  change : ChangedFile,
  hunk : ReviewHunk,
) -> @mention_context.ReviewChanges? {
  guard self.review_root() is Some(root) &&
    self.review_source(change) is Some(source) &&
    self.docs.get(@resource.join_relative(root, change.path)) is Some(doc) &&
    doc.visible_diff() is Some((original, modified)) else {
    return None
  }
  let excerpt : @mention_context.ChangeExcerpt = {
    original: selected_context_lines(original, hunk.old_ranges),
    modified: selected_context_lines(modified, hunk.new_ranges),
  }
  if excerpt.is_empty() {
    None
  } else {
    Some({ source, excerpts: [excerpt], })
  }
}

///|
pub fn State::with_review_context_reveal(
  self : State,
  selection : @mention_context.ReviewChanges,
) -> State {
  { ..self, review_context_reveal: Some(selection), }
}

///|
fn review_context_intersects(
  selection : @mention_context.ReviewChanges,
  hunk : ReviewHunk,
) -> Bool {
  selection.excerpts.any(excerpt => {
    excerpt.original.any(line => {
      hunk.old_ranges.any(range => {
        line.number >= range.start_line_number &&
        line.number < range.end_line_number_exclusive
      })
    }) ||
    excerpt.modified.any(line => {
      hunk.new_ranges.any(range => {
        line.number >= range.start_line_number &&
        line.number < range.end_line_number_exclusive
      })
    })
  })
}

///|
fn reveal_context_in_editor(
  editor : @viewer.DiffEditor,
  selection : @mention_context.ReviewChanges,
  old_offset : Int32?,
  new_offset : Int32?,
) -> Bool {
  guard editor.is_diff_up_to_date() else { return false }
  for index, hunk in editor.get_hunks() {
    if review_context_intersects(
        selection,
        ReviewHunk::from_diff_hunk(hunk, old_offset, new_offset),
      ) {
      if index == 0 {
        editor.reveal_first_diff()
      } else {
        editor.select_hunk(index - 1)
        ignore(editor.reveal_next_change())
      }
      return true
    }
  }
  false
}

///|
fn review_context_layout_ready(editor : @viewer.DiffEditor) -> Bool {
  // The logical diff can finish before the first layout publishes visual
  // hunks. Its visible changes distinguish that pending layout from a ready
  // comparison with no visible changes. The active-hunk callback retries the
  // reveal once the renderer has committed those hunks.
  editor.is_diff_up_to_date() &&
  (
    !editor.get_hunks().is_empty() ||
    projected_review_file_changes(editor) is None
  )
}

///|
fn reveal_pending_review_context(
  state : State,
  target : ReviewHunkBridgeTarget,
) -> Unit {
  guard state.review_context_reveal is Some(selection) &&
    target.change.path.0 == selection.source.file &&
    target.ready else {
    return
  }
  if !state.accepts_review_context(selection) {
    (target.dispatch)(
      ReviewContextRevealFinished(source=selection.source, found=false),
    )
    return
  }
  let found = if target.surface is ReviewLineSurface {
    guard mounted_diff_editor() is Some(editor) &&
      review_context_layout_ready(editor) else {
      return
    }
    reveal_context_in_editor(editor, selection, Some(0), Some(0))
  } else {
    guard target.semantic_keys.all(key => {
      semantic_review_editors.get(key) is Some(entry) &&
      review_context_layout_ready(entry.editor)
    }) else {
      return
    }
    let mut found = false
    for key in target.semantic_keys {
      if semantic_review_editors.get(key) is Some(entry) &&
        reveal_context_in_editor(
          entry.editor,
          selection,
          semantic_feedback_line_offset(entry.section, SemanticReviewOriginal),
          semantic_feedback_line_offset(entry.section, SemanticReviewModified),
        ) {
        semantic_review_active_key.val = Some(key)
        reveal_semantic_review_item_start(entry.host)
        found = true
        break
      }
    }
    found
  }
  (target.dispatch)(
    ReviewContextRevealFinished(source=selection.source, found~),
  )
}

///|
fn append_review_context_action(
  actions : @dom.Element,
  state : State,
  target : ReviewHunkBridgeTarget,
  selection : @mention_context.ReviewChanges,
) -> (State) -> Unit {
  let coverage = Ref(selection.coverage(state.review_context))
  let send = fn(adding : Bool) {
    guard review_hunk_bridge_target.val is Some(current) &&
      current.owner == target.owner &&
      current.change == target.change &&
      current.review_generation == target.review_generation &&
      current.surface_generation == target.surface_generation else {
      return
    }
    (current.dispatch)(
      ReviewContextChanged(owner=current.owner, selection~, adding~),
    )
  }
  let control = @dom.document().create_element("div")
  control.set_attribute("class", "review-hunk-context")
  let button = @dom.document().create_element("button")
  button.set_attribute("type", "button")
  button.set_attribute("class", "review-hunk-context-button")
  button.set_attribute("data-hunk-action", "context")
  // Constant icon markup; selected source is only ever inserted as text.
  button.set_inner_html(
    "<svg width=\"14\" height=\"14\" viewBox=\"0 0 24 24\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.8\" aria-hidden=\"true\"><path d=\"M21 11 12 20a6 6 0 0 1-8-8L14 2a4 4 0 0 1 6 6L9 19a2 2 0 0 1-3-3L16 6\"/></svg>",
  )
  let label_element = @dom.document().create_element("span")
  label_element.set_attribute("class", "review-hunk-context-label")
  let label_text = @dom.document().create_text_node("")
  label_element.append_child(label_text.as_node())
  button.append_child(label_element.as_node())
  control.append_child(button.as_node())
  let items : Array[@dom.Element] = []
  let menu = @dom.document().create_element("div")
  menu.set_attribute("class", "menu-surface review-hunk-context-menu")
  menu.set_attribute("role", "menu")
  menu.set_attribute("hidden", "")
  let set_open = fn(open : Bool, restore_focus : Bool) {
    let changed = if open {
      menu.has_attribute("hidden")
    } else {
      !menu.has_attribute("hidden")
    }
    if !changed {
      return
    }
    if open {
      menu.remove_attribute("hidden")
    } else {
      menu.set_attribute("hidden", "")
    }
    button.set_attribute("aria-expanded", if open { "true" } else { "false" })
    (target.dispatch)(
      if open {
        ReviewContextMenuOpened
      } else {
        ReviewContextMenuClosed
      },
    )
    if !open && restore_focus {
      @base_browser.focus_prevent_scroll(button)
    }
  }
  button.add_event_listener("click", event => {
    event.stop_propagation()
    if coverage.val != @mention_context.PartlyIncluded {
      send(coverage.val is @mention_context.NotIncluded)
    } else if menu.has_attribute("hidden") {
      set_open(true, false)
    } else {
      set_open(false, false)
    }
  })
  control.add_event_listener("keydown", event => {
    guard coverage.val == @mention_context.PartlyIncluded &&
      event.to_keyboard_event() is Some(key) else {
      return
    }
    if key.key() == "Escape" {
      event.prevent_default()
      event.stop_propagation()
      set_open(false, true)
    } else if key.key() == "ArrowDown" || key.key() == "ArrowUp" {
      event.prevent_default()
      event.stop_propagation()
      set_open(true, false)
      let items = [ for item in menu.query_selector_all("button") => item ]
      guard !items.is_empty() else { return }
      let current = items.search_by(item => {
        @base_browser.element_contains_active_element(item)
      })
      let next = match current {
        Some(index) =>
          (
            index +
            (if key.key() == "ArrowDown" { 1 } else { items.length() - 1 })
          ) %
          items.length()
        None => if key.key() == "ArrowDown" { 0 } else { items.length() - 1 }
      }
      @base_browser.focus_prevent_scroll(items[next])
    }
  })
  for
    (label, adding) in [
      (ui(viewer_locale(), AddRemainingChanges), true),
      (ui(viewer_locale(), RemoveIncludedChanges), false),
    ] {
    let item = @dom.document().create_element("button")
    item.set_attribute("type", "button")
    item.set_attribute("role", "menuitem")
    item.append_child(@dom.document().create_text_node(label).as_node())
    item.add_event_listener("click", event => {
      event.stop_propagation()
      set_open(false, true)
      send(adding)
    })
    menu.append_child(item.as_node())
    items.push(item)
  }
  control.append_child(menu.as_node())
  actions.append_child(control.as_node())
  let previous : Ref[(@mention_context.ContextCoverage, @i18n.Locale)?] = Ref(
    None,
  )
  let refresh = fn(state : State) {
    let next = selection.coverage(state.review_context)
    let locale = viewer_locale()
    if previous.val == Some((next, locale)) {
      return
    }
    previous.val = Some((next, locale))
    coverage.val = next
    actions.set_attribute(
      "data-context",
      match next {
        @mention_context.NotIncluded => "none"
        @mention_context.PartlyIncluded => "partial"
        @mention_context.Included => "full"
      },
    )
    let label = match next {
      @mention_context.NotIncluded => ui(viewer_locale(), AddToContext)
      @mention_context.PartlyIncluded => ui(viewer_locale(), PartlyInContext)
      @mention_context.Included => ui(viewer_locale(), InContext)
    }
    button.set_attribute("aria-label", label)
    button.set_attribute(
      "aria-pressed",
      match next {
        @mention_context.NotIncluded => "false"
        @mention_context.PartlyIncluded => "mixed"
        @mention_context.Included => "true"
      },
    )
    button.set_attribute(
      "title",
      if next is @mention_context.Included {
        ui(viewer_locale(), RemoveHunkContext)
      } else {
        label
      },
    )

    label_text.set_node_value(@js.Nullable::from_option(Some(label)))
    if next is @mention_context.PartlyIncluded {
      button.set_attribute("aria-haspopup", "menu")
      button.set_attribute(
        "aria-expanded",
        if menu.has_attribute("hidden") {
          "false"
        } else {
          "true"
        },
      )
    } else {
      set_open(false, false)
      button.remove_attribute("aria-haspopup")
      button.remove_attribute("aria-expanded")
    }
    for
      index, label in [
        ui(locale, AddRemainingChanges),
        ui(locale, RemoveIncludedChanges),
      ] {
      // Labels are trusted localization strings; keep the menu buttons and
      // their listeners stable when language or coverage changes.
      if items.get(index) is Some(item) {
        item.set_inner_html("")
        item.append_child(@dom.document().create_text_node(label).as_node())
      }
    }
  }
  refresh(state)
  refresh
}

///|
fn close_review_context_menus(
  emit : @cmd.Emit[Msg],
  restore_focus~ : Bool = false,
) -> Unit {
  let mut closed = false
  for control in @dom.document().query_selector_all(".review-hunk-context") {
    if control.query_selector(".review-hunk-context-menu") is Some(menu) &&
      !menu.has_attribute("hidden") {
      menu.set_attribute("hidden", "")
      if control.query_selector(".review-hunk-context-button") is Some(button) {
        button.set_attribute("aria-expanded", "false")
        if restore_focus {
          @base_browser.focus_prevent_scroll(button)
        }
      }
      closed = true
    }
  }
  if closed {
    ignore(emit(ReviewContextMenuClosed))
  }
}

///|
priv suberror ReviewContextDismiss {
  ReviewContextDismiss(@cmd.Emit[Msg])
}

///|
fn review_context_dismiss_loader(
  payload : Error,
  _scheduler : &@cmd.Scheduler,
) -> @sub.RunningSub? {
  let emit = match payload {
    ReviewContextDismiss(emit) => emit
    _ => return None
  }
  let target = @dom.document().as_event_target()
  let listener : @dom.Listener = event => {
    for control in @dom.document().query_selector_all(".review-hunk-context") {
      if !@base_browser.event_target_has_matching_ancestor(
          event, control, ".review-hunk-context",
        ) &&
        control.query_selector(".review-hunk-context-menu") is Some(menu) &&
        !menu.has_attribute("hidden") {
        close_review_context_menus(emit)
        return
      }
    }
  }
  target.add_event_listener_with_options("pointerdown", listener, capture=true)
  target.add_event_listener_with_options("focusin", listener, capture=true)
  Some({
    unload: _ => {
      target.remove_event_listener_with_options(
        "pointerdown",
        listener,
        capture=true,
      )
      target.remove_event_listener_with_options(
        "focusin",
        listener,
        capture=true,
      )
    },
    update_tagger: _ => (),
  })
}

///|
fn review_context_dismiss_subscription(dispatch : @cmd.Emit[Msg]) -> @sub.Sub {
  @sub.custom_sub(
    "review-context-dismiss",
    @sub.Local,
    ReviewContextDismiss(dispatch),
    review_context_dismiss_loader,
  )
}
