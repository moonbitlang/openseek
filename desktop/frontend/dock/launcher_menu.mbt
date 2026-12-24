// Presentation commands for the new-tab popup. Open state stays with its caller.

///|
priv struct LauncherMenu {
  toggle : @cmd.Cmd
  dismiss : @cmd.Cmd
}

///|
/// Like ui/select, open in the browser's top layer after rendering.
/// CSS anchors handle fitting around the trigger; no panel-width arithmetic
/// or application-owned geometry is needed.
fn LauncherMenu::toggle(self : LauncherMenu) -> @cmd.Cmd {
  @cmd.batch([
    self.toggle,
    @cmd.custom_cmd(
      _ => {
        if @dom.document().get_element_by_id("dock-new-tab-menu").to_option()
          is Some(element) &&
          element.to_html_element() is Some(menu) {
          menu.show_popover()
          @menu.focus_item(element)
        }
      },
      kind=@cmd.after_render,
    ),
  ])
}

///|
fn LauncherMenu::dismiss(self : LauncherMenu) -> @cmd.Cmd {
  @cmd.batch([
    self.dismiss,
    @cmd.custom_cmd(
      _ => {
        if @dom.document().get_element_by_id("dock-new-tab").to_option()
          is Some(element) &&
          element.to_html_element() is Some(button) {
          button.focus()
        }
      },
      kind=@cmd.after_render,
    ),
  ])
}

///|
/// Menu actions use arrow navigation without pretending to be selected values.
fn LauncherMenu::keydown(
  self : LauncherMenu,
  event : @dom.KeyboardEvent,
) -> @cmd.Cmd {
  match @menu.navigation(event) {
    Some(Dismiss) => self.dismiss()
    Some(Move(target)) => {
      event.prevent_default()
      @menu.move_menu_focus_cmd(content_id="dock-new-tab-menu", target~)
    }
    None => @cmd.none
  }
}
