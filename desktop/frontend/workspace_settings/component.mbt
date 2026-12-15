// Workspace settings is a stable native dialog. The root owns its target
// and persistence; this component owns only native dialog visibility.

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
  target : Target?
  settings : SettingsSnapshot
  error : String?
}

///|
pub fn Input::inactive() -> Input {
  { target: None, settings: Unloaded, error: None, }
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
  locale~ : @i18n.Locale = English,
  input : Input,
  actions : Actions,
) -> Array[@html.Html] {
  guard input.target is Some(target) else { return [] }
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
  [
    @rui.dialog_header([
      @rui.dialog_title(
        id="workspace-settings-title",
        ui(locale, WorkspaceSettingsLabel),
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
  ]
}

///|
/// Each visibility transition schedules the native dialog operation after
/// layout while keeping the dialog element itself mounted.
fn dialog_component(
  locale : @rabbita.Val[@i18n.Locale],
  input : @rabbita.Val[Input],
  actions : Actions,
  opening : Bool,
) -> @rabbita.Val[@html.Html] {
  let (mounted, _) = @rabbita.create_state_with_init(
    init=_ => {
      (
        (),
        if opening {
          @dialog.show(DialogId)
        } else {
          @dialog.close(DialogId)
        },
      )
    },
    update=(state, _ : Unit, _) => (state, @cmd.none),
  )
  mounted.view3(input, locale, (_, input, locale) => {
    @rui.dialog(
      id=DialogId,
      class="dialog-size-medium dialog-scroll-layout",
      close_label=ui(locale, CloseLabel),
      closedby="any",
      on_cancel=@dialog.close(DialogId),
      on_close=_ => actions.dismiss,
      attrs=@html.Attrs::build()
        .aria_labelledby("workspace-settings-title")
        .aria_describedby("workspace-settings-description"),
      dialog_contents(locale~, input, actions),
    )
  })
}

///|
/// Visibility changes schedule `@dialog.show` or `@dialog.close`. Ordinary
/// setting or locale updates keep the dialog mounted without re-triggering it.
pub fn component(
  locale : @rabbita.Val[@i18n.Locale],
  input : @rabbita.Val[Input],
  actions : Actions,
) -> @rabbita.Val[@html.Html] {
  input
  .map(input => input.target is Some(_))
  .switch_by(opening => dialog_component(locale, input, actions, opening), by=opening => {
    if opening {
      "open"
    } else {
      "closed"
    }
  })
}

///|
/// The component's exported `Eq` methods are promoted explicitly, keeping
/// the package's public interface stable across toolchain upgrades.
pub extend Input with Eq::{equal, not_equal}

///|
pub extend SettingsSnapshot with Eq::{equal, not_equal}

///|
pub extend Target with Eq::{equal, not_equal}
