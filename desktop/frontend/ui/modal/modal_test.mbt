///|
test "controlled modal view and subparts construct valid Val[Html]" {
  let closed : @rabbita.Val[@html.Html] = @modal.view(
    id="settings-dialog",
    target=@rabbita.Val::constant((None : Unit?)),
    on_close=@cmd.none,
    before_open=_dialog => (),
    on_open_sub=_close => @sub.none,
    class="dialog-size-medium",
    children=(m, _target) => {
      @rabbita.Val::constant(
        @html.fragment([
          @modal.header([
            @modal.title(modal=m, "Settings"),
            @modal.close_button(modal=m, aria_label="Close", "×"),
          ]),
          @modal.description(modal=m, "Manage workspace preferences."),
          @modal.footer([
            @html.button(type_="button", on_click=m.close(), "Done"),
          ]),
        ]),
      )
    },
  )
  ignore(closed)

  let busy = @rabbita.Val::constant(true)
  let target : @rabbita.Val[String?] = @rabbita.Val::constant(None)
  let targeted : @rabbita.Val[@html.Html] = @modal.view(
    id="confirm-delete-dialog",
    target~,
    on_close=@cmd.none,
    aria_label=target.map(t => t.map_or("Confirm", id => "Delete " + id)),
    close_on_escape=busy.map(b => !b),
    close_on_backdrop=busy.map(b => !b),
    children=(m, id_val) => {
      id_val.view(id => {
        @html.fragment([
          @modal.header(@modal.title(modal=m, "Delete " + id)),
          @modal.footer([@modal.close_button(modal=m, disabled=true, "Cancel")]),
        ])
      })
    },
  )
  ignore(targeted)
}
