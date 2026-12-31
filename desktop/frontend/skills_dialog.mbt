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
let skills_diagram_renderers : @markdown.DiagramRenderers = DiagramRenderers(() => {
  ()
})

///|
fn sync_skills_diagrams(open~ : Bool, dark_mode~ : Bool) -> @cmd.Cmd {
  @cmd.custom_cmd(kind=AfterRender, _ => {
    if open &&
      @dom.document().get_element_by_id("skill-detail-dialog").to_option()
      is Some(dialog) {
      skills_diagram_renderers.refresh(dialog, dark_mode~)
    } else {
      skills_diagram_renderers.dispose()
    }
  })
}

///|
fn should_sync_skills_diagrams(previous : Model, model : Model) -> Bool {
  !@mobile_shell.owns(TranscriptOnly) &&
  !@mobile_shell.owns(Skills) &&
  (model.skills_detail_dialog_open() || previous.skills_detail_dialog_open())
}

///|
fn reconcile_skills_diagrams(previous : Model, model : Model) -> @cmd.Cmd {
  if should_sync_skills_diagrams(previous, model) {
    sync_skills_diagrams(
      open=model.skills_detail_dialog_open(),
      dark_mode=model.display.theme.is_dark(model.system_dark),
    )
  } else {
    @cmd.none
  }
}

///|
fn Model::skills_detail_dialog_open(self : Model) -> Bool {
  self.skills_dialog_open &&
  self.skills.detail_open(self.skills_input().library) &&
  self.skills_input().available()
}

///|
fn skills_detail_dialog_modal(
  state : @rabbita.Val[Model],
  skills_input : @rabbita.Val[@skills.Input],
  skills_state : @rabbita.Val[@skills.State],
  locale : @rabbita.Val[@i18n.Locale],
  dispatch : @cmd.Emit[Msg],
) -> @rabbita.Val[@html.Html] {
  @modal.view(
    id="skill-detail-dialog",
    target=state.map(model => {
      if model.skills_detail_dialog_open() {
        Some(())
      } else {
        None
      }
    }),
    on_close=dispatch(Skills(@skills.BackToList)),
    // Fall back to the Skills search input when the originating `.skill-summary`
    // card is removed (e.g. via filter or uninstall) while detail is open.
    trigger_id="skills-search",
    on_open_sub=close => {
      @dismiss.on_back("skill-detail-dialog-back", level=TopLayer, _ => close)
    },
    class="dialog-scroll-layout dialog-size-medium dialog-surface",
    children=(modal, _) => {
      skills_state.view3(skills_input, locale, (skills, input, locale) => {
        @html.fragment([
          @modal.header([
            @modal.title(modal~, @skills.detail_title(locale)),
            @modal.close_button(
              modal~,
              aria_label=shell_text(locale, DismissLabel),
              title=shell_text(locale, DismissLabel),
              @icons.icon(@icons.icon_close),
            ),
          ]),
          @html.div(
            class="dialog-scroll-body dialog-content",
            @skills.detail_view(locale~, skills, input),
          ),
        ])
      })
    },
  )
}
