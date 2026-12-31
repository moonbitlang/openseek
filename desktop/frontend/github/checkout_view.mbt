///|
#derive(Eq)
pub struct CheckoutNotice {
  message : String
  dismiss : String?
  toggle : String?
  details : String?
}

///|
pub fn Checkout::notice(
  self : Checkout,
  locale : @i18n.Locale,
) -> CheckoutNotice? {
  let message = match self.phase {
    Running =>
      if self.updating {
        ui(locale, UpdatingCheckout(self.number))
      } else {
        ui(locale, CheckingOut(self.number))
      }
    Failed(message, _) => "PR #\{self.number}: \{message}"
    Confirming => return None
  }
  let details = if self.phase is Failed(_, details) { details } else { None }
  Some({
    message,
    dismiss: if self.phase is Failed(_, _) {
      Some(ui(locale, DismissCheckout))
    } else {
      None
    },
    toggle: details.map(_ => {
      ui(locale, if self.show_details { HideDetails } else { ShowDetails })
    }),
    details: if self.show_details {
      details
    } else {
      None
    },
  })
}

///|
pub fn checkout_notification(
  locale~ : @i18n.Locale,
  state : State,
  emit : @cmd.Emit[Msg],
) -> @html.Html {
  guard state.checkout is Some(checkout) &&
    checkout.notice(locale) is Some(notice) else {
    return @html.nothing
  }
  let failed = notice.dismiss is Some(_)
  @ui.notification(if failed { Failure } else { Progress }, [
    @html.div(class="github-checkout-message", [
      @icons.icon(if failed { @icons.icon_error } else { @icons.icon_sync }),
      @html.span(notice.message),
      if notice.dismiss is Some(dismiss) {
        @ui.icon_button(
          dismiss,
          @icons.icon(@icons.icon_close),
          class="tab-action",
          on_click=emit(DismissCheckout),
        )
      } else {
        @html.nothing
      },
    ]),
    if notice.toggle is Some(toggle) {
      @html.div([
        @ui.button(
          variant=Secondary,
          compact=true,
          class="github-more",
          attrs=@html.Attrs::build().aria_expanded(
            checkout.show_details.to_string(),
          ),
          on_click=emit(ToggleCheckoutDetails),
          toggle,
        ),
        if notice.details is Some(details) {
          @html.pre(class="github-checkout-details", details)
        } else {
          @html.nothing
        },
      ])
    } else {
      @html.nothing
    },
  ])
}

///|
pub fn Checkout::native_confirmation(
  self : Checkout,
  locale : @i18n.Locale,
  control : (String, String, Msg, Bool) -> Json,
) -> Json {
  let number = self.number
  {
    "title": ui(locale, UncommittedChanges),
    "message": ui(
      locale,
      if self.updating {
        BeforeUpdate(number)
      } else {
        BeforeCheckout(number)
      },
    ),
    "actions": [
      control("stash", ui(locale, StashChanges), ConfirmCheckout(Stash), false),
      control(
        "discard",
        ui(locale, DiscardChanges),
        ConfirmCheckout(Discard),
        true,
      ),
      control(
        "carry",
        ui(locale, if self.updating { UpdateAnyway } else { CheckoutAnyway }),
        ConfirmCheckout(Carry),
        false,
      ),
      control("cancel", ui(locale, CancelLabel), CheckoutDialogClosed, false),
    ],
  }
}

///|
pub const CheckoutDialogId : String = "github-checkout-dialog"

///|
#derive(Eq)
priv struct CheckoutConfirmTarget {
  number : Int32
  updating : Bool
}

///|
pub fn checkout_dialog(
  locale~ : @rabbita.Val[@i18n.Locale],
  state~ : @rabbita.Val[State],
  emit~ : @cmd.Emit[Msg],
  on_open_sub? : (@cmd.Cmd) -> @sub.Sub,
) -> @rabbita.Val[@html.Html] {
  let target : @rabbita.Val[CheckoutConfirmTarget?] = state.map(state => {
    if @mobile_shell.owns(WorkspacePanel) {
      None
    } else {
      match state.checkout {
        Some({ number, updating, phase: Confirming, .. }) =>
          Some({ number, updating, })
        _ => None
      }
    }
  })
  let aria_label = target.map2(locale, (checkout, locale) => {
    match checkout {
      Some({ number, updating: true, }) =>
        ui(locale, UncommittedBeforeUpdate(number))
      Some({ number, updating: false, }) =>
        ui(locale, UncommittedBeforeCheckout(number))
      None => ui(locale, UncommittedChanges)
    }
  })
  @modal.view(
    id=CheckoutDialogId,
    target~,
    on_close=emit(CheckoutDialogClosed),
    aria_label~,
    on_open_sub?,
    class="dialog-size-small",
    children=(modal, confirm_val) => {
      confirm_val.view2(locale, (confirm, locale) => {
        @html.fragment([
          @modal.header(@modal.title(modal~, ui(locale, UncommittedChanges))),
          @html.div(
            ui(
              locale,
              if confirm.updating {
                BeforeUpdate(confirm.number)
              } else {
                BeforeCheckout(confirm.number)
              },
            ),
          ),
          @modal.footer(class="github-checkout-choices", [
            @rui.button(
              variant=Default,
              on_click=emit(ConfirmCheckout(Stash)),
              ui(locale, StashChanges),
            ),
            @rui.button(
              variant=Outline,
              class="github-checkout-discard",
              on_click=emit(ConfirmCheckout(Discard)),
              ui(locale, DiscardChanges),
            ),
            @rui.button(
              variant=Outline,
              on_click=emit(ConfirmCheckout(Carry)),
              if confirm.updating {
                ui(locale, UpdateAnyway)
              } else {
                ui(locale, CheckoutAnyway)
              },
            ),
            @rui.button(
              variant=Outline,
              on_click=modal.close(),
              ui(locale, CancelLabel),
            ),
          ]),
        ])
      })
    },
  )
}

///|
fn focus_checkout_action(number : Int32) -> @cmd.Cmd {
  @cmd.custom_cmd(_ => restore_checkout_focus(number), kind=@cmd.after_render)
}

///|
// language = javascript
extern "js" fn restore_checkout_focus(number : Int32) -> Unit =
  #| number => [...document.querySelectorAll(`.github-review-update, .github-checkout[data-pr-number="${number}"]`)].find(element => element.getClientRects().length)?.focus()
