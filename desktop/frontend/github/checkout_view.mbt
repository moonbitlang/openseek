///|
pub fn checkout_notification(
  locale~ : @i18n.Locale,
  state : State,
  emit : @cmd.Emit[Msg],
) -> @html.Html {
  guard state.checkout is Some(checkout) else { return @html.nothing }
  let failed = checkout.phase is Failed(_, _)
  let message = match checkout.phase {
    Running =>
      if checkout.updating {
        ui(locale, UpdatingCheckout(checkout.number))
      } else {
        ui(locale, CheckingOut(checkout.number))
      }
    Failed(message, _) => "PR #\{checkout.number}: \{message}"
    Confirming => return @html.nothing
  }
  @html.div(
    class="github-checkout-notification" +
      (if failed { " failed" } else { " pending" }),
    attrs=@html.Attrs::build().role(if failed { "alert" } else { "status" }),
    [
      @html.div(class="github-checkout-message", [
        @icons.icon(if failed { @icons.icon_error } else { @icons.icon_sync }),
        @html.span(message),
        if failed {
          @html.button(
            class="tab-action",
            title=ui(locale, DismissCheckout),
            attrs=@html.Attrs::build().aria_label(ui(locale, DismissCheckout)),
            on_click=emit(DismissCheckout),
            @icons.icon(@icons.icon_close),
          )
        } else {
          @html.nothing
        },
      ]),
      if checkout.phase is Failed(_, Some(details)) {
        @html.div([
          @ui.button(
            variant=Secondary,
            compact=true,
            class="github-more",
            attrs=@html.Attrs::build().aria_expanded(
              checkout.show_details.to_string(),
            ),
            on_click=emit(ToggleCheckoutDetails),
            if checkout.show_details {
              ui(locale, HideDetails)
            } else {
              ui(locale, ShowDetails)
            },
          ),
          if checkout.show_details {
            @html.pre(class="github-checkout-details", details)
          } else {
            @html.nothing
          },
        ])
      } else {
        @html.nothing
      },
    ],
  )
}

///|
pub fn checkout_dialog(
  locale~ : @i18n.Locale,
  state : State,
  emit : @cmd.Emit[Msg],
) -> @html.Html {
  let checkout = state.checkout.filter(checkout => checkout.phase is Confirming)
  @rui.dialog(
    id="github-checkout-dialog",
    class="dialog-size-small",
    show_close=false,
    on_close=_ => emit(CheckoutDialogClosed),
    attrs=@html.Attrs::build().aria_label(
      match checkout {
        Some({ number, updating: true, .. }) =>
          ui(locale, UncommittedBeforeUpdate(number))
        Some({ number, .. }) => ui(locale, UncommittedBeforeCheckout(number))
        None => ui(locale, UncommittedChanges)
      },
    ),
    if checkout is Some({ number, updating, .. }) {
      [
        @rui.dialog_header(@rui.dialog_title(ui(locale, UncommittedChanges))),
        @html.div(
          ui(
            locale,
            if updating {
              BeforeUpdate(number)
            } else {
              BeforeCheckout(number)
            },
          ),
        ),
        @rui.dialog_footer(class="github-checkout-choices", [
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
            if updating {
              ui(locale, UpdateAnyway)
            } else {
              ui(locale, CheckoutAnyway)
            },
          ),
          @rui.button(
            variant=Outline,
            on_click=@dialog.close("github-checkout-dialog"),
            ui(locale, CancelLabel),
          ),
        ]),
      ]
    } else {
      []
    },
  )
}

///|
fn focus_checkout_action(number : Int32) -> @cmd.Cmd {
  @cmd.custom_cmd(_ => restore_checkout_focus(number), kind=@cmd.after_render)
}

///|
extern "js" fn restore_checkout_focus(number : Int32) -> Unit =
  #| number => [...document.querySelectorAll(`.github-review-update, .github-checkout[data-pr-number="${number}"]`)].find(element => element.getClientRects().length)?.focus()
