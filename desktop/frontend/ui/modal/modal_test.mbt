///|
test "root, content, trigger_attrs, and modal subparts construct valid Val[Html]" {
  let basic : @rabbita.Val[@html.Html] = @modal.root(
    id="settings-modal",
    on_open_sub=_close => @sub.none,
    children=(m : @modal.Modal[Unit]) => {
      let trigger = m
        .is_open()
        .view(open => {
          @html.button(
            id="settings-open-btn",
            type_="button",
            attrs=m.trigger_attrs(open~),
            on_click=m.open(target=(), trigger_id="settings-open-btn"),
            "Open Settings",
          )
        })
      let surface = @modal.content(
        modal=m,
        aria_describedby=m.description_id(),
        class="dialog-size-medium",
        children=_target => {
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
      trigger.view2(surface, (t, s) => @html.fragment([t, s]))
    },
  )
  ignore(basic)

  let busy = @rabbita.Val::constant(true)
  let targeted : @rabbita.Val[@html.Html] = @modal.root(
    id="confirm-delete",
    on_open_change=_open => @cmd.none,
    children=(m : @modal.Modal[String]) => {
      let toggle_btn = m
        .is_open()
        .view(open => {
          @html.button(
            type_="button",
            attrs=m.trigger_attrs(open~),
            on_click=m.toggle(target="item-1"),
            "Delete",
          )
        })
      let surface = @modal.content(
        modal=m,
        aria_label=m
          .target()
          .map(t => t.map_or("Confirm", id => "Delete " + id)),
        close_on_escape=busy.map(b => !b),
        close_on_backdrop=busy.map(b => !b),
        children=target => {
          target.view(id => {
            @html.fragment([
              @modal.header(@modal.title(modal=m, "Delete " + id)),
              @modal.footer([
                @modal.close_button(modal=m, disabled=true, "Cancel"),
              ]),
            ])
          })
        },
      )
      toggle_btn.view2(surface, (b, s) => @html.fragment([b, s]))
    },
  )
  ignore(targeted)
}
