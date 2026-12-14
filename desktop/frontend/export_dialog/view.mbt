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
  if hosted && !self.is_open() {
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
          @html.p(
            class="export-error",
            if file {
              failure.text(locale)
            } else {
              dynamic_text(locale, DSignInFailure(failure.text(locale)))
            },
          ),
          @rui.button(on_click=emit(SignIn), ui(locale, RetrySignIn)),
        ])
      Failed(failure) => @html.div(class="export-error", failure.text(locale))
      Saved(path~, opened~) =>
        @html.div(
          if opened {
            dynamic_text(locale, DSaved(path))
          } else {
            dynamic_text(locale, DSavedNotOpened(path))
          },
        )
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
                @html.div(class="export-error", ui(locale, CannotCopy))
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
            File(HostFile(_, { path, .. }) | CloudFile(path~, ..)) =>
              [@rui.dialog_description(path)]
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
fn share_progress_view(
  locale : @i18n.Locale,
  progress : @protocol.ShareProgress,
) -> @html.Html {
  let label = match progress {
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
  @rui.progress(aria_label=label, aria_value_text=label, children=[
    @rui.progress_label(label),
  ])
}
