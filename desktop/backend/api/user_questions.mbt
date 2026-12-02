///|
fn ApiState::question_tools(self : ApiState) -> Array[@mcp.Tool] {
  [
    self.questions.tool(
      session => {
        guard self.hub.active_starts
          .values()
          .find_first(run => run.session == session)
          is Some(run) else {
          raise @mcp.ToolError("question requires an active turn")
        }
        Some(run.run_id)
      },
      () => self.publish(UserQuestions(self.questions.snapshot())),
    ),
  ]
}

///|
async fn ApiState::run_user_questions(self : ApiState) -> Unit {
  self.questions.run(
    (session, text, id) => {
      self.deliver_session_input(session, text, id, retry_dropped=true)
    },
    (session, message) => {
      self.publish(
        AgentEvent({
          run_id: None,
          session,
          event: SessionError(error=message),
        }),
      )
    },
  )
}
