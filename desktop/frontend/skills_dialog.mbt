///|
fn Model::native_skills_toolbar(self : Model) -> @skills.ToolbarPage? {
  guard self.skills_dialog_open && self.native_toolbar_uncovered() else {
    return None
  }
  Some(
    self.skills.native_toolbar_page(
      self.skills_input(),
      account_epoch=self.account_epoch,
      title=@sidebar_messages.text(self.locale, Skills),
      dismiss=shell_text(self.locale, DismissLabel),
    ),
  )
}

///|
fn Model::skills_detail_dialog_open(self : Model) -> Bool {
  self.skills_dialog_open &&
  self.skills.detail_open(self.skills_input().library) &&
  self.skills_input().available()
}

///|
fn skills_dialog_attrs(title : String, native_toolbar : Bool) -> @html.Attrs {
  let attrs = @html.Attrs::build().aria_labelledby(title)
  if native_toolbar {
    attrs.data_set("native-skills-toolbar", "")
  } else {
    attrs
  }
}

///|
fn skills_detail_dialog_view(
  dispatch : @cmd.Emit[Msg],
  locale : @i18n.Locale,
  content : @html.Html,
  native_toolbar~ : Bool,
) -> @html.Html {
  @rui.dialog(
    id="skill-detail-dialog",
    class="dialog-size-medium dialog-scroll-layout",
    show_close=!native_toolbar,
    close_label=shell_text(locale, DismissLabel),
    on_close=_ => {
      @cmd.batch([
        if native_toolbar {
          @cmd.none
        } else {
          dispatch(Skills(@skills.BackToList))
        },
        @cmd.custom_cmd(_ => {
          // Native close restores a surviving card. A filter or uninstall can
          // remove that button while the detail is open.
          let doc = @dom.document()
          if doc.query_selector(".skills-page .skill-summary:focus").to_option()
            is None &&
            doc
            .query_selector("#skills-dialog:modal #skills-search")
            .to_option()
            is Some(element) &&
            element.to_html_element() is Some(search) {
            search.focus()
          }
        }),
      ])
    },
    attrs=skills_dialog_attrs("skill-detail-dialog-title", native_toolbar),
    on_cancel=dispatch(Skills(@skills.BackToList)),
    [
      @rui.dialog_header([
        @rui.dialog_title(
          id="skill-detail-dialog-title",
          @skills.detail_title(locale),
        ),
      ]),
      @html.div(class="dialog-scroll-body dialog-content", [content]),
    ],
  )
}
