///|
/// Park settled Cloud documents only. A loading tab is a bookmark whose next
/// activation starts a new read under the new owner's request epoch.
fn State::switch_documents(
  self : State,
  owner : @interop.ConversationIdentity,
  open_files : Array[@common.Uri],
) -> (
  Map[@common.Uri, Doc],
  Map[@interop.ConversationIdentity, Map[@common.Uri, Doc]],
) {
  let cached = self.cloud_documents.copy()
  if self.owner is Some(@interop.Cloud(..) as previous) {
    let settled = self.docs.filter((_, doc) => !(doc.state is TabLoading))
    if settled.is_empty() {
      cached.remove(previous)
    } else {
      cached[previous] = settled
    }
  }
  let parked = if owner is @interop.Cloud(..) {
    cached.get(owner)
  } else {
    None
  }
  let docs : Map[@common.Uri, Doc] = Map([])
  for path in open_files {
    docs[path] = parked
      .bind(docs => docs.get(path))
      .unwrap_or({
        name: @resource.label(path),
        state: TabLoading,
        review: None,
        stale: false,
      })
  }
  cached.remove(owner)
  (docs, cached)
}

///|
/// A background generation invalidates the parked documents without starting
/// reads. Activation uses the same default size limit as a manual refresh.
fn State::invalidate_cloud_documents(
  self : State,
  owner : @interop.ConversationIdentity,
) -> State {
  guard self.cloud_documents.get(owner) is Some(docs) else { return self }
  let cloud_documents = self.cloud_documents.copy()
  cloud_documents[owner] = docs.map((_, doc) => { ..doc, stale: true, })
  { ..self, cloud_documents, }
}

///|
priv enum CloudPruneScope {
  OneSession(Array[String])
  AccountRetirement(Array[String])
}

///|
fn[V] prune_cloud_uri_map(
  entries : Map[@common.Uri, V],
  scope : CloudPruneScope,
) -> Map[@common.Uri, V] {
  let kept : Map[@common.Uri, V] = Map([])
  for uri, value in entries {
    let text = uri.to_string()
    let drop = match scope {
      OneSession(prefixes) => prefixes.any(prefix => text.has_prefix(prefix))
      AccountRetirement(surviving_roots) =>
        (
          text.has_prefix("openseek-cloud://") ||
          text.has_prefix("openseek-cloud-artifact://")
        ) &&
        !surviving_roots.any(prefix => text.has_prefix(prefix))
    }
    if !drop {
      kept[uri] = value
    }
  }
  kept
}

///|
fn[V] retain_settled_document_uris(
  entries : Map[@common.Uri, V],
  docs : Map[@common.Uri, Doc],
  cloud_documents : Map[@interop.ConversationIdentity, Map[@common.Uri, Doc]],
) -> Map[@common.Uri, V] {
  let kept : Map[@common.Uri, V] = Map([])
  for uri, value in entries {
    let mut live = docs
      .get(uri)
      .map_or(false, doc => !(doc.state is TabLoading))
    if !live {
      for _, parked in cloud_documents {
        if parked.contains(uri) {
          live = true
          break
        }
      }
    }
    if live {
      kept[uri] = value
    }
  }
  kept
}

///|
/// Account retirement clears every parked strip; deletion clears one session.
/// Only document data, saved reading positions, and per-document presentation
/// choices live beyond the active view.
pub fn forget_cloud_files(
  state : State,
  account : String,
  session? : String,
) -> (State, @cmd.Cmd) {
  let matches = fn(owner : @interop.ConversationIdentity) {
    owner is @interop.Cloud(account=current, session=id) &&
    current == account &&
    session.map_or(true, session => session == id)
  }
  let cloud_documents = state.cloud_documents.copy()
  let commands : Array[@cmd.Cmd] = []
  for owner in cloud_documents.keys().to_array() {
    if matches(owner) {
      cloud_documents.remove(owner)
    }
  }
  let active = state.owner.map_or(false, matches)
  if active {
    commands.push(clear_document())
  }
  let prune_scope = match session {
    Some(id) => {
      let prefixes : Array[String] = []
      if @resource.cloud_root(@cloud.cloud_origin, account, id) is Some(uri) {
        commands.push(forget_cloud_view_states(uri))
        prefixes.push(uri.to_string())
      }
      if @resource.cloud_artifact_root(@cloud.cloud_origin, account, id)
        is Some(uri) {
        commands.push(forget_cloud_view_states(uri))
        prefixes.push(uri.to_string())
      }
      OneSession(prefixes)
    }
    None => {
      let surviving_roots : Array[String] = []
      let record_surviving = (owner_account : String, owner_session : String) => {
        if @resource.cloud_root(
            @cloud.cloud_origin, owner_account, owner_session,
          )
          is Some(root) {
          surviving_roots.push(root.to_string())
        }
        if @resource.cloud_artifact_root(
            @cloud.cloud_origin, owner_account, owner_session,
          )
          is Some(root) {
          surviving_roots.push(root.to_string())
        }
      }
      for owner in cloud_documents.keys() {
        if owner is @interop.Cloud(account=owner_account, session=owner_session) {
          record_surviving(owner_account, owner_session)
        }
      }
      if !active &&
        state.owner
        is Some(@interop.Cloud(account=owner_account, session=owner_session)) {
        record_surviving(owner_account, owner_session)
      }
      commands.push(forget_unmatched_cloud_view_states(surviving_roots))
      AccountRetirement(surviving_roots)
    }
  }
  let office_outlines = prune_cloud_uri_map(state.office_outlines, prune_scope)
  let office_slide_notes = prune_cloud_uri_map(
    state.office_slide_notes,
    prune_scope,
  )
  let office_slides = prune_cloud_uri_map(state.office_slides, prune_scope)
  let office_zoom_preferences = prune_cloud_uri_map(
    state.office_zoom_preferences,
    prune_scope,
  )
  let mbti_view_modes = if active {
    Map([])
  } else {
    prune_cloud_uri_map(state.mbti_view_modes, prune_scope)
  }
  let moon_mod_view_modes = if active {
    Map([])
  } else {
    prune_cloud_uri_map(state.moon_mod_view_modes, prune_scope)
  }
  let package_graphs = if active {
    Map([])
  } else {
    prune_cloud_uri_map(state.package_graphs, prune_scope)
  }
  let background_review_requests = if active {
    Map([])
  } else {
    prune_cloud_uri_map(state.background_review_requests, prune_scope)
  }
  let markdown_view_modes = prune_cloud_uri_map(
    state.markdown_view_modes,
    prune_scope,
  )
  let clear_search = active || session is None
  (
    {
      ..state,
      download: if active {
        None
      } else {
        state.download
      },
      cloud_documents,
      pdf_jobs: prune_cloud_uri_map(state.pdf_jobs, prune_scope),
      pdf_recovery: prune_cloud_uri_map(state.pdf_recovery, prune_scope),
      office_outlines,
      office_slide_notes,
      office_slides,
      office_zoom_preferences,
      mbti_view_modes,
      moon_mod_view_modes,
      package_graphs,
      background_review_requests,
      history_docs: if active {
        Map([])
      } else {
        state.history_docs
      },
      markdown_view_modes,
      office_query: if clear_search {
        ""
      } else {
        state.office_query
      },
      office_search_match: if clear_search {
        None
      } else {
        state.office_search_match
      },
      office_navigation: if active {
        None
      } else {
        state.office_navigation
      },
      oversized_navigation: if active {
        None
      } else {
        state.oversized_navigation
      },
      office_selection: if active {
        None
      } else {
        state.office_selection
      },
      office_selection_comment: if active {
        None
      } else {
        state.office_selection_comment
      },
      excel_copy_selection: if active {
        None
      } else {
        state.excel_copy_selection
      },
      excel_copy_feedback: if active {
        None
      } else {
        state.excel_copy_feedback
      },
      office_region_request: if active {
        None
      } else {
        state.office_region_request
      },
      office_region: if active {
        None
      } else {
        state.office_region
      },
      pdf_capture: if active {
        None
      } else {
        state.pdf_capture
      },
      docs: if active {
        Map([])
      } else {
        state.docs
      },
      request_epoch: if active {
        state.request_epoch + 1
      } else {
        state.request_epoch
      },
      cloud_surface_epoch: if active {
        state.cloud_surface_epoch + 1
      } else {
        state.cloud_surface_epoch
      },
    },
    @cmd.batch(commands),
  )
}
