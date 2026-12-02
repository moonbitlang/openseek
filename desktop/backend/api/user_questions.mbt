///|
fn ApiState::question_tools(self : ApiState) -> Array[@mcp.Tool] {
  [
    self.hub.questions.tool(
      session => {
        guard self.hub.active_starts.values().any(run => run.session == session) else {
          raise @mcp.ToolError("question requires an active turn")
        }
      },
      () => self.publish(UserQuestions(self.hub.questions.snapshot())),
    ),
  ]
}

///|
async fn ApiState::run_user_questions(self : ApiState) -> Unit {
  self.hub.questions.run(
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
