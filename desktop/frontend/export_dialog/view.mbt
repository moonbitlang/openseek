///|
fn dialog_contents(
  modal~ : @modal.Modal,
  locale~ : @i18n.Locale,
  model : Model,
  emit : @cmd.Emit[Msg],
  allow_share~ : Bool,
) -> @html.Html {
  guard model.content is Some(content) else { return @html.nothing }
  let file = content.source is File(_)
  let busy = content.operation.busy()
  let close_label = ui(locale, if file { CloseLabel } else { CloseDialog })
  let header = @modal.header([
    @modal.title(
      modal~,
      ui(locale, if file { ShareFile } else { ExportConversation }),
    ),
    @modal.close_button(
      modal~,
      aria_label=close_label,
      title=close_label,
      @icons.icon(@icons.icon_close),
    ),
  ])
  let actions = @modal.footer([
    if file {
      @html.nothing
    } else {
      @rui.button(
        variant=Outline,
        disabled=busy,
        on_click=emit(Download),
        if content.operation is Downloading {
          ui(locale, SavingLabel)
        } else {
          ui(locale, DownloadLabel)
        },
      )
    },
    if allow_share {
      @rui.button(
        disabled=busy || content.publication is Some(_),
        on_click=emit(Share),
        if content.operation is Sharing(_) {
          ui(locale, SharingLabel)
        } else {
          ui(locale, ShareLabel)
        },
      )
    } else {
      @html.nothing
    },
  ])
  let status = match content.operation {
    Ready => @html.nothing
    Downloading => @html.span(ui(locale, ChooseSavePath))
    Sharing(progress) =>
      if file {
        @html.span(ui(locale, SharingLabel))
      } else {
        share_progress_view(locale, progress)
      }
    SigningIn =>
      @html.div(class="account-sign-in", [
        @html.span(ui(locale, CompleteBrowserSignIn)),
        @rui.button(
          variant=Outline,
          on_click=modal.close(),
          ui(locale, CancelSignIn),
        ),
      ])
    SignInRequired =>
      @html.div([
        @html.p(
          ui(
            locale,
            if file {
              FileSignInDescription
            } else {
              SignInDescription
            },
          ),
        ),
        @rui.button(on_click=emit(SignIn), ui(locale, SignInLabel)),
      ])
    SignInFailed(failure) =>
      @html.div([
        @ui.inline_error(
          announce=Inherit,
          if file {
            failure.text(locale)
          } else {
            dynamic_text(locale, DSignInFailure(failure.text(locale)))
          },
        ),
        @rui.button(on_click=emit(SignIn), ui(locale, RetrySignIn)),
      ])
    Failed(failure) => @ui.inline_error(failure.text(locale), announce=Inherit)
    Saved(path~, opened~) => @html.div(saved_label(locale, path, opened))
  }
  let publication = if content.publication is Some({ url, copy, }) {
    [
      @html.div(
        class="export-status",
        attrs=@html.Attrs::build().aria_live("polite"),
        @html.div([
          @html.div(class="export-link-row", [
            @rui.input(
              value=url,
              read_only=true,
              attrs=@html.Attrs::build().aria_label(ui(locale, ShareLink)),
            ),
            @rui.button(
              variant=Outline,
              size=Icon,
              class=if copy is Copied { "export-copy-success" } else { "" },
              title=ui(locale, CopyClipboard),
              // Keep success feedback in the icon; the accessible name
              // also reports it without adding visible status text.
              attrs=@html.Attrs::build().aria_label(
                if copy is Copied {
                  ui(locale, LinkCopied)
                } else {
                  ui(locale, CopyShareLink)
                },
              ),
              on_click=@clipboard.copy(
                Text(url),
                copied=emit(
                  ClipboardFinished(generation=model.generation, Ok(())),
                ),
                failed=message => {
                  emit(
                    ClipboardFinished(generation=model.generation, Err(message)),
                  )
                },
              ),
              @icons.icon(
                if copy is Copied {
                  @icons.icon_check
                } else {
                  @icons.icon_copy
                },
              ),
            ),
            if file {
              @ui.button_link(
                variant=Secondary,
                href=url,
                target=Blank,
                rel="noopener noreferrer",
                escape=true,
                title=ui(locale, OpenShareLink),
                attrs=@html.Attrs::build().aria_label(ui(locale, OpenShareLink)),
                @icons.icon_link_external(),
              )
            } else {
              @html.nothing
            },
          ]),
          match copy {
            Available | Copied => @html.nothing
            Failed(_) =>
              @ui.inline_error(ui(locale, CannotCopy), announce=Inherit)
          },
        ]),
      ),
    ]
  } else {
    []
  }
  @html.fragment([
    header,
    @html.div(
      [
        ..match content.source {
          File(source) =>
            [
              @html.p(
                attrs=@html.Attrs::build().data_set("slot", "modal-description"),
                file_source_display_path(source),
              ),
            ]
          _ => []
        },
        @modal.description(
          modal~,
          ui(
            locale,
            if file {
              FileShareDescription
            } else if allow_share {
              ExportDescription
            } else {
              ExportDownloadDescription
            },
          ),
        ),
        @html.div(
          class="export-status",
          attrs=@html.Attrs::build().aria_live("polite"),
          status,
        ),
        ..publication,
      ],
    ),
    actions,
  ])
}

///|
/// Controlled top-layer export / file-share modal mounted via `ui/modal` only
/// while `state` is open and the mobile shell does not own `Transfers`.
///
/// A dismissed file share can still own an in-flight upload (`visible == false`
/// while `content` remains `Some(_)`); `target` gates on `is_open()` so the
/// dialog unmounts cleanly on dismiss and remounts if reopened.
pub fn component(
  id_prefix~ : String = "conversation-export",
  locale~ : @rabbita.Val[@i18n.Locale],
  emit~ : @cmd.Emit[Msg],
  state~ : @rabbita.Val[Model],
  allow_share~ : @rabbita.Val[Bool] = @rabbita.Val::constant(true),
  on_open_sub? : (@cmd.Cmd) -> @sub.Sub,
) -> @rabbita.Val[@html.Html] {
  let dialog_id = "\{id_prefix}-dialog"
  let target : @rabbita.Val[Model?] = state.map(model => {
    if @mobile_shell.owns(Transfers) || !model.is_open() {
      None
    } else {
      Some(model)
    }
  })
  @modal.view(
    id=dialog_id,
    target~,
    on_close=emit(Close),
    aria_describedby="\{dialog_id}-description",
    before_open=@mobile_shell.prepare_transfer_dialog,
    on_open_sub=close => {
      let transfer_sub = @mobile_shell.hosted_transfer_subscription(
        "\{dialog_id}-hosted-transfer",
      )
      match on_open_sub {
        Some(extra) => @sub.batch([transfer_sub, extra(close)])
        None => transfer_sub
      }
    },
    class="dialog-size-medium dialog-surface",
    children=(modal, model_val) => {
      model_val.view3(locale, allow_share, (model, locale, allow_share) => {
        dialog_contents(modal~, locale~, model, emit, allow_share~)
      })
    },
  )
}

///|
fn saved_label(locale : @i18n.Locale, path : String?, opened : Bool) -> String {
  match path {
    None => ui(locale, SavedLabel)
    Some(path) =>
      dynamic_text(
        locale,
        if opened {
          DSaved(path)
        } else {
          DSavedNotOpened(path)
        },
      )
  }
}

///|
fn share_progress_view(
  locale : @i18n.Locale,
  progress : @protocol.ShareProgress,
) -> @html.Html {
  let label = share_progress_label(locale, progress)
  @rui.progress(aria_label=label, aria_value_text=label, children=[
    @rui.progress_label(label),
  ])
}

///|
fn share_progress_label(
  locale : @i18n.Locale,
  progress : @protocol.ShareProgress,
) -> String {
  match progress {
    Preparing => ui(locale, PreparingConversation)
    Connecting(attempt~) =>
      ui(locale, if attempt > 1 { RetryingShare } else { ConnectingShare })
    Uploading(attempt~) =>
      ui(
        locale,
        if attempt > 1 {
          RetryingShare
        } else {
          UploadingConversation
        },
      )
    Waiting(attempt~) =>
      if attempt > 1 {
        "\{ui(locale, RetryingShare)} \{ui(locale, WaitingForShare)}"
      } else {
        ui(locale, WaitingForShare)
      }
  }
}

///|
fn file_source_display_path(source : FileSource) -> String {
  match source {
    HostFile(_, { path, .. }) | CloudFile(path~, scope=Workspace, ..) => path
    CloudFile(path~, scope=Artifact, ..) =>
      @workspace_file_ref.artifact_display_path(path)
  }
}

///|
pub fn Model::native_form(
  self : Model,
  locale : @i18n.Locale,
  allow_share~ : Bool,
) -> @mobile_shell.Form[Msg] {
  let form : @mobile_shell.Form[Msg] = @mobile_shell.Form::new()
  guard self.content is Some(content) && self.visible else { return form }
  let file = content.source is File(_)
  let busy = content.operation.busy()
  form.navigation(
    ui(locale, if file { ShareFile } else { ExportConversation }),
    ui(locale, if file { CloseLabel } else { CloseDialog }),
    Close,
  )
  if content.source is File(source) {
    form.text(file_source_display_path(source))
  }
  form.text(
    ui(
      locale,
      if file {
        FileShareDescription
      } else if allow_share {
        ExportDescription
      } else {
        ExportDownloadDescription
      },
    ),
  )
  match content.operation {
    Ready => ()
    Downloading => form.text(ui(locale, ChooseSavePath))
    Sharing(progress) =>
      form.text(
        if file {
          ui(locale, SharingLabel)
        } else {
          share_progress_label(locale, progress)
        },
      )
    SigningIn => {
      form.text(ui(locale, CompleteBrowserSignIn))
      form.button("cancel", ui(locale, CancelSignIn), Close)
    }
    SignInRequired => {
      form.text(
        ui(locale, if file { FileSignInDescription } else { SignInDescription }),
      )
      form.button("login", ui(locale, SignInLabel), SignIn)
    }
    SignInFailed(failure) => {
      form.text(failure.text(locale), error=true)
      form.button("login", ui(locale, RetrySignIn), SignIn)
    }
    Failed(failure) => form.text(failure.text(locale), error=true)
    Saved(path~, opened~) => form.text(saved_label(locale, path, opened))
  }
  if content.publication is Some(publication) {
    form.items.push({
      "kind": "share",
      "title": ui(locale, ShareLink),
      "copy": ui(locale, CopyShareLink),
      "value": publication.url,
      "copied": ui(locale, LinkCopied),
    })
  }
  if !file {
    form.button(
      "download",
      ui(
        locale,
        if content.operation is Downloading {
          SavingLabel
        } else {
          DownloadLabel
        },
      ),
      Download,
      enabled=!busy,
    )
  }
  if allow_share {
    form.button(
      "share",
      ui(
        locale,
        if content.operation is Sharing(_) {
          SharingLabel
        } else {
          ShareLabel
        },
      ),
      Share,
      enabled=!busy && content.publication is None,
    )
  }
  form
}
