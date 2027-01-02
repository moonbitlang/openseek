///|
fn Model::native_chat_banner(self : Model) -> NativeSurface? {
  guard self.screen is Chat && self.navigation.phase is Active else {
    return None
  }
  let form : @mobile_shell.Form[Msg] = @mobile_shell.Form::new()
  let locale = self.locale
  fn archived(action : Msg, enabled : Bool) -> NativeSurface {
    {
      form,
      fields: {
        "kind": "archived",
        "title": Json::string(shell_text(locale, ArchivedReadOnly)),
        "detail": Json::string(shell_text(locale, RestoreBeforeContinue)),
        "action": form.control(
          "restore",
          shell_text(locale, RestoreLabel),
          action,
          enabled~,
        ),
      },
    }
  }
  match self.chat_column() {
    CloudTranscript(..) if self.cloud_archived() &&
      self.cloud_identity() is Some(Cloud(account~, session~)) =>
      Some(
        archived(
          SetArchived(Cloud(account~, session~), false),
          !self.cloud.metadata_saves.contains(session),
        ),
      )
    Transcript(conversation=conv, ..) if conv.is_archived_read_only() =>
      Some(
        archived(
          SetArchived(
            Host({ channel: conv.device, session: conv.session_id, }),
            false,
          ),
          true,
        ),
      )
    Transcript(conversation=conv, ..) if self.scheduled_session_read_only(conv) =>
      Some({
        form,
        fields: {
          "kind": "scheduled",
          "title": Json::string(ui(locale, ScheduledTasks)),
          "detail": Json::string(shell_text(locale, ScheduleReadOnly)),
          "action": form.control(
            "openSchedules",
            shell_text(locale, ViewTask),
            OpenSchedules,
          ),
        },
      })
    _ => None
  }
}
