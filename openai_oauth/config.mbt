///|
/// Public OAuth client ID used by Codex CLI and Pi for ChatGPT Plus/Pro PKCE login.
pub const DefaultClientId : String = "app_EMoamEEZ73f0CkXaXp7hrann"

///|
/// OpenAI OAuth authorization endpoint.
pub const DefaultAuthorizeUrl : String = "https://auth.openai.com/oauth/authorize"

///|
/// OpenAI OAuth token exchange and refresh endpoint.
pub const DefaultTokenUrl : String = "https://auth.openai.com/oauth/token"

///|
/// Loopback callback URI registered for the local PKCE login listener.
pub const DefaultRedirectUri : String = "http://localhost:1455/auth/callback"

///|
/// Default TCP port for the local loopback OAuth callback listener.
pub const DefaultCallbackPort : Int32 = 1455

///|
/// Default OAuth scopes requested during ChatGPT Plus/Pro login.
pub const DefaultScope : String = "openid profile email offline_access"

///|
/// Client originator identifier sent during authorization, model catalog, and Responses requests.
pub const DefaultOriginator : String = "codex_cli_rs"

///|
/// Default ChatGPT backend Codex Responses API endpoint.
pub const DefaultResponsesUrl : String = "https://chatgpt.com/backend-api/codex/responses"

///|
/// Default ChatGPT backend Codex models catalog endpoint.
pub const DefaultModelsUrl : String = "https://chatgpt.com/backend-api/codex/models"

///|
/// Default client version sent when listing Codex models and calling Responses.
pub const DefaultClientVersion : String = "0.173.0"

///|
/// Environment variable specifying the locked OpenAI OAuth credentials file path.
pub const StoreFileEnv : String = "OPENSEEK_OPENAI_OAUTH_FILE"

///|
/// Configuration for OpenAI OAuth PKCE authentication and token refresh.
#derive(Debug, Eq)
pub(all) struct Config {
  client_id : String
  authorize_url : String
  token_url : String
  redirect_uri : String
  callback_port : Int32
  scope : String
  originator : String
  models_url : String
  client_version : String
}

///|
/// Returns the default Pi / Codex CLI compatible OpenAI OAuth configuration.
pub fn Config::default() -> Config {
  {
    client_id: DefaultClientId,
    authorize_url: DefaultAuthorizeUrl,
    token_url: DefaultTokenUrl,
    redirect_uri: DefaultRedirectUri,
    callback_port: DefaultCallbackPort,
    scope: DefaultScope,
    originator: DefaultOriginator,
    models_url: DefaultModelsUrl,
    client_version: DefaultClientVersion,
  }
}

///|
/// User-Agent header matching the Codex client identity and version.
pub fn Config::user_agent(self : Config) -> String {
  "\{self.originator}/\{self.client_version}"
}

///|
/// Error raised by OpenAI OAuth authentication, parsing, or token storage.
#derive(Debug, Eq)
pub(all) suberror OAuthError {
  OAuthError(String)
  OAuthTransientError(String)
}

///|
pub impl Show for OAuthError with fn output(self, logger) {
  match self {
    OAuthError(message) | OAuthTransientError(message) =>
      logger.write_string(message)
  }
}
