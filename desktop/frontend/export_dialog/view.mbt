///|
/// A dismissed file share can still own an upload. Only the visible form
/// needs a browser dialog in a native presentation.
pub fn Model::view(
  locale~ : @i18n.Locale = English,
  self : Model,
  emit : @cmd.Emit[Msg],
  allow_share~ : Bool = true,
) -> @html.Html {
  let hosted = @mobile_shell.owns(Presentation)
  if @mobile_shell.owns(Transfers) || (hosted && !self.is_open()) {
    return @html.nothing
  }
  let id = "\{self.id_prefix}-dialog"
  // Let the browser restore focus before on_close retires the hosted form.
  let close = if hosted { @dialog.close(id) } else { emit(Close) }
  let children = if self.content is Some(content) {
    let file = content.source is File(_)
    let busy = content.operation.busy()
    let header = @rui.dialog_header([
      @rui.dialog_title(
        id="\{self.id_prefix}-title",
        ui(locale, if file { ShareFile } else { ExportConversation }),
      ),
    ])
    let actions = @rui.dialog_footer([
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
          @rui.button(variant=Outline, on_click=close, ui(locale, CancelSignIn)),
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
      Failed(failure) =>
        @ui.inline_error(failure.text(locale), announce=Inherit)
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
                    ClipboardFinished(generation=self.generation, Ok(())),
                  ),
                  failed=message => {
                    emit(
                      ClipboardFinished(
                        generation=self.generation,
                        Err(message),
                      ),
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
                  attrs=@html.Attrs::build().aria_label(
                    ui(locale, OpenShareLink),
                  ),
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
    [
      header,
      @html.div(
        [
          ..match content.source {
            File(source) =>
              [@rui.dialog_description(file_source_display_path(source))]
            _ => []
          },
          @rui.dialog_description(
            id="\{self.id_prefix}-description",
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
    ]
  } else {
    []
  }
  @rui.dialog(
    id~,
    class="dialog-size-medium",
    close_label=ui(
      locale,
      if self.content is Some({ source: File(_), .. }) {
        CloseLabel
      } else {
        CloseDialog
      },
    ),
    on_close=_ => emit(Close),
    on_cancel=close,
    attrs=@html.Attrs::build()
      .aria_labelledby("\{self.id_prefix}-title")
      .aria_describedby("\{self.id_prefix}-description"),
    children,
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
