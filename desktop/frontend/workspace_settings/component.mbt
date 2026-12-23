// Workspace settings is a controlled top-layer modal. The root owns its
// target and persistence; `ui/modal` owns dialog mounting, focus, and
// dismissal.

///|
/// The workspace settings values the dialog renders. `Unloaded` means the
/// first authoritative read for this workspace has not landed yet; the
/// controls render disabled with display-only placeholder values until a
/// `Loaded` snapshot arrives.
#derive(Eq)
pub(all) enum SettingsSnapshot {
  Unloaded
  Loaded(
    worktree_mode~ : Bool,
    checkout_submodules~ : Bool,
    submodule_checkout_timeout_seconds~ : Int32,
  )
}

///|
/// The workspace being configured, independent of the conversation underneath.
#derive(Eq)
pub(all) struct Target {
  channel : @interop.ChannelId
  workspace : @common.Uri
}

///|
#derive(Eq)
pub(all) struct Input {
  target : Target
  settings : SettingsSnapshot
  error : String?
}

///|
const DialogId = "workspace-settings-dialog"

///|
/// Parent-owned persistence messages this component re-emits. Captured at
/// construction and never stored in the component Model, so a workspace
/// switch under a mounted component cannot leak an old identity.
pub(all) struct Actions {
  dismiss : @cmd.Cmd
  choose_default_mode : (@interop.ChannelId, @common.Uri, String) -> @cmd.Cmd
  choose_submodules : (@interop.ChannelId, @common.Uri, String) -> @cmd.Cmd
  choose_submodule_timeout : (@interop.ChannelId, @common.Uri, String) -> @cmd.Cmd
}

///|
fn dialog_contents(
  modal~ : @modal.Modal,
  locale~ : @i18n.Locale = English,
  input : Input,
  actions : Actions,
) -> @html.Html {
  let target = input.target
  let workspace = target.workspace
  let disabled = input.settings is Unloaded
  // Unloaded settings render with display-only placeholders; the controls
  // stay disabled so these values are never acted on.
  let (worktree_mode, checkout_submodules, submodule_checkout_timeout_seconds) = match
    input.settings {
    Loaded(
      worktree_mode~,
      checkout_submodules~,
      submodule_checkout_timeout_seconds~,
    ) =>
      (worktree_mode, checkout_submodules, submodule_checkout_timeout_seconds)
    Unloaded => (false, true, 10)
  }
  let conversation_rows : Array[@html.Html] = [
    @ui.form_row(
      ui(locale, NewChatsLabel),
      [
        @ui.settings_segmented(label=ui(locale, NewChatsLabel), disabled~, [
          {
            label: ui(locale, LocalLabel),
            active: !worktree_mode,
            on_click: if worktree_mode {
              (actions.choose_default_mode)(
                target.channel,
                target.workspace,
                "local",
              )
            } else {
              @cmd.none
            },
          },
          {
            label: ui(locale, WorktreeLabel),
            active: worktree_mode,
            on_click: if worktree_mode {
              @cmd.none
            } else {
              (actions.choose_default_mode)(
                target.channel,
                target.workspace,
                "worktree",
              )
            },
          },
        ]),
      ],
      desc=ui(locale, NewChatsDescription),
    ),
  ]
  let timeout_options : Array[(Int32, String, UiMessage)] = [
    (5, "5", FiveSeconds),
    (10, "10", TenSeconds),
    (30, "30", ThirtySeconds),
    (60, "60", SixtySeconds),
  ]
  let worktree_rows : Array[@html.Html] = [
    @ui.form_row(
      ui(locale, SubmodulesLabel),
      [
        @ui.switch_control(
          enabled=checkout_submodules,
          label=ui(locale, WorktreeSubmodules),
          disabled~,
          on_click=(actions.choose_submodules)(
            target.channel,
            target.workspace,
            if checkout_submodules {
              "skip"
            } else {
              "checkout"
            },
          ),
        ),
      ],
      desc=ui(locale, SubmodulesDescription),
    ),
    @ui.form_row(
      ui(locale, CheckoutTimeout),
      [
        @ui.settings_segmented(
          label=ui(locale, SubmoduleTimeout),
          disabled~,
          timeout_options.map(option => {
            let (seconds, wire, label) = option
            let active = submodule_checkout_timeout_seconds == seconds
            {
              label: ui(locale, label),
              active,
              on_click: if active {
                @cmd.none
              } else {
                (actions.choose_submodule_timeout)(
                  target.channel,
                  target.workspace,
                  wire,
                )
              },
            }
          }),
        ),
      ],
      desc=ui(locale, TimeoutDescription),
    ),
  ]
  @html.fragment([
    @modal.header([
      @modal.title(modal~, ui(locale, WorkspaceSettingsLabel)),
      @modal.close_button(
        modal~,
        aria_label=ui(locale, CloseLabel),
        title=ui(locale, CloseLabel),
        @icons.icon(@icons.icon_close),
      ),
    ]),
    @html.div(class="dialog-scroll-body dialog-content", [
      @html.div(
        id="workspace-settings-description",
        class="workspace-settings-identity",
        [
          @html.div(class="workspace-settings-name", @resource.label(workspace)),
          @html.div(class="page-subtitle", workspace.path),
        ],
      ),
      @html.div(class="form-layout", [
        @ui.form_section(
          icon=@icons.icon_comment_discussion,
          ui(locale, ConversationsLabel),
          conversation_rows,
          card=true,
        ),
        @ui.form_section(
          icon=@icons.icon_worktree,
          ui(locale, WorktreesLabel),
          worktree_rows,
          card=true,
        ),
      ]),
      if input.error is Some(message) {
        @html.div(
          class="workspace-settings-error",
          attrs=@html.Attrs::build().role("alert"),
          message,
        )
      } else {
        @html.nothing
      },
    ]),
  ])
}

///|
/// Controlled workspace settings modal mounted only while `input` is `Some(_)`.
pub fn component(
  locale : @rabbita.Val[@i18n.Locale],
  input : @rabbita.Val[Input?],
  actions : Actions,
) -> @rabbita.Val[@html.Html] {
  @modal.view(
    id=DialogId,
    target=input,
    on_close=actions.dismiss,
    aria_describedby="workspace-settings-description",
    class="dialog-size-medium dialog-scroll-layout",
    children=(modal, open_input) => {
      open_input.view2(locale, (input, locale) => {
        dialog_contents(modal~, locale~, input, actions)
      })
    },
  )
}

///|
/// The component's exported `Eq` methods are promoted explicitly, keeping
/// the package's public interface stable across toolchain upgrades.
pub extend Input with Eq::{equal, not_equal}

///|
pub extend SettingsSnapshot with Eq::{equal, not_equal}

///|
pub extend Target with Eq::{equal, not_equal}
