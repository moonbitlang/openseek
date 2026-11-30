///|
/// Native tools are scoped to the signed-in desktop account.
priv struct CloudMcpClient {
  token : String
  dispatcher : @mcp.Dispatcher
}

///|
fn ApiState::cloud_mcp_client(
  self : ApiState,
  account : String,
) -> CloudMcpClient raise {
  guard self.auth.account() is Some(credentials) &&
    credentials.user.user_id == account else {
    raise @host.HostError("Cloud MCP account is no longer signed in")
  }
  // A changed account retires all old question state. In-flight callbacks also
  // check the client identity before publishing or delivering anything.
  self.cloud_clients.retain((id, _) => id == account)
  if self.cloud_clients.get(account) is Some(client) &&
    client.token == credentials.token {
    return client
  }
  guard self.cloud_browser is Some(browser) else {
    raise @host.HostError("Cloud client tools require the desktop window")
  }
  let client : CloudMcpClient = {
    token: credentials.token,
    dispatcher: Dispatcher(
      [browser(account), self.preview_tool(account~)],
      version=self.app_version,
    ),
  }
  self.cloud_clients[account] = client
  client
}

///|
async fn ApiState::cloud_mcp(
  self : ApiState,
  request : @protocol.CloudMcpRequest,
) -> Json {
  let account = request.account()
  let client = self.cloud_mcp_client(account)
  match request {
    Dispatch(session~, message~, ..) =>
      client.dispatcher.dispatch(message, session~).unwrap_or(null)
  }
}
