///|
fn validate_auth_provider(matches : @argparse.Matches) -> Unit raise {
  let provider = match matches.values.get("service") {
    Some([value, ..]) => value.trim().to_lower()
    _ => "openai"
  }
  match provider {
    "openai" | "openai-oauth" | "openai_oauth" | "chatgpt" => ()
    other => fail("unsupported auth provider: \{other} (supported: openai)")
  }
}

///|
fn auth_browser_notice(outcome : @open_in_browser.Outcome) -> String {
  match outcome {
    Launched => "Opened sign-in page in your default browser."
    Skipped(reason) =>
      "Did not open a browser (\{reason}); open the URL above manually."
    Failed(error) =>
      "Could not open a browser (\{error}); open the URL above manually."
  }
}

///|
fn format_model_line(model : @openai_oauth.ModelInfo) -> String {
  let parts : Array[String] = [model.slug]
  if model.display_name != model.slug && !model.display_name.is_blank() {
    parts.push("(\{model.display_name})")
  }
  if model.context_window is Some(window) {
    parts.push("context=\{window}")
  }
  if model.supports_images {
    parts.push("images")
  }
  if !model.supported_reasoning_levels.is_empty() {
    let levels = model.supported_reasoning_levels.join("/")
    parts.push("reasoning=\{levels}")
  }
  parts.join("  ")
}

///|
async fn write_stderr(line : String) -> Unit {
  @stdio.stderr.text.write("\{line}\n")
}

///|
async fn run_auth_login(matches : @argparse.Matches) -> Unit {
  validate_auth_provider(matches)
  let manual = matches.flags.get("manual").unwrap_or(false)
  let store_path = @openai_oauth.default_store_path()
  let session = @openai_oauth.LoginSession::new(store_path~)
  let creds = if manual {
    write_stderr("Open this URL in your browser to sign in with ChatGPT:")
    write_stderr("  \{session.authorize_url()}")
    write_stderr("")
    write_stderr("Paste the full redirect URL or authorization code:")
    let line = @stdio.stdin.text.read_until("\n")
    guard line is Some(raw) else {
      fail("cancelled: no callback input received")
    }
    match @openai_oauth.parse_manual_input(raw, expected_state=session.state) {
      Granted(code) => session.complete_with_code(code)
      Denied(reason) => fail("OpenAI sign-in was declined: \{reason}")
      Invalid(reason) => fail(reason)
    }
  } else {
    let mut completed : @openai_oauth.Credentials? = None
    let ready_listening : @async.Queue[Bool] = Queue(kind=Blocking(1))
    @async.with_task_group(group => {
      group.spawn_bg(no_wait=true, () => {
        for ;; {
          let line = @stdio.stdin.text.read_until("\n") catch { _ => None }
          guard line is Some(raw) else {
            let listening = ready_listening.get()
            if !listening {
              session.cancel()
            }
            break
          }
          if raw.trim().is_empty() {
            continue
          }
          try session.submit_manual(raw) catch {
            err => write_stderr("Invalid callback input (\{err}); try again:")
          } noraise {
            _ => break
          }
        }
      })
      completed = Some(
        session.wait_and_complete(bind_loopback=true, on_ready=(url, listening) => {
          ignore(ready_listening.try_put(listening) catch { _ => false })
          group.spawn_bg(no_wait=true, () => {
            write_stderr(
              "Open this URL in your browser to sign in with ChatGPT:",
            )
            write_stderr("  \{url}")
            write_stderr(auth_browser_notice(@open_in_browser.open(url)))
            if listening {
              write_stderr(
                "Waiting for callback on http://localhost:\{@openai_oauth.DefaultCallbackPort}/auth/callback (or paste the redirect URL here)...",
              )
            } else {
              write_stderr(
                "Local port \{@openai_oauth.DefaultCallbackPort} is busy. After signing in, paste the redirect URL or code here:",
              )
            }
          })
        }),
      )
    })
    match completed {
      Some(creds) => creds
      None => fail("OpenAI sign-in did not complete")
    }
  }
  let identity = match (creds.email, creds.plan_type) {
    (Some(email), Some(plan)) => "\{email} (\{plan})"
    (Some(email), None) => email
    (None, Some(plan)) => "\{creds.account_id} (\{plan})"
    (None, None) => creds.account_id
  }
  println("Signed in to OpenAI as \{identity}.")
  println("Credentials saved to \{store_path}.")
  let models : Array[@openai_oauth.ModelInfo] = @openai_oauth.fetch_models(
    path=store_path,
  ) catch {
    err => {
      write_stderr("Warning: failed to fetch live OpenAI model list: \{err}")
      []
    }
  }
  if !models.is_empty() {
    println("Available models (\{models.length()}):")
    for model in models {
      println("  \{format_model_line(model)}")
    }
  }
}

///|
async fn run_auth_logout(matches : @argparse.Matches) -> Unit {
  validate_auth_provider(matches)
  let store_path = @openai_oauth.default_store_path()
  @openai_oauth.clear_credentials(path=store_path)
  println("Removed OpenAI OAuth credentials from \{store_path}.")
}

///|
async fn run_auth_status() -> Unit {
  let store_path = @openai_oauth.default_store_path()
  let st = @openai_oauth.status(path=store_path)
  if !st.signed_in {
    println("OpenAI OAuth: signed out (store: \{store_path})")
    return
  }
  println("OpenAI OAuth: signed in")
  if st.email is Some(email) {
    println("  email: \{email}")
  }
  if st.plan_type is Some(plan) {
    println("  plan: \{plan}")
  }
  if st.account_id is Some(account_id) {
    println("  account_id: \{account_id}")
  }
  println("  store: \{store_path}")
  match
    (Ok(@openai_oauth.load_cached_models(path=store_path)) catch {
      err => Err(err)
    }) {
    Ok(cached) =>
      if cached.is_empty() {
        println("  cached_models: 0 (run `openseek auth models` to refresh)")
      } else {
        let default_slug = @openai_oauth.default_model_slug(cached).unwrap_or(
          "",
        )
        println(
          "  cached_models: \{cached.length()} (default: \{default_slug})",
        )
      }
    Err(err) =>
      println(
        "  cached_models: unavailable (\{err}; run `openseek auth models` to refresh)",
      )
  }
}

///|
async fn run_auth_models() -> Unit {
  let store_path = @openai_oauth.default_store_path()
  let models = @openai_oauth.fetch_models(path=store_path)
  if models.is_empty() {
    println("No visible OpenAI models were returned for this account.")
    return
  }
  for model in models {
    println(format_model_line(model))
  }
}

///|
/// Execute the `openseek auth <subcommand>` CLI command.
pub async fn run_auth_command(matches : @argparse.Matches) -> Unit {
  guard matches.subcommand is Some((name, sub)) else {
    fail("missing auth subcommand (login, logout, status, or models)")
  }
  match name {
    "login" => run_auth_login(sub)
    "logout" => run_auth_logout(sub)
    "status" => run_auth_status()
    "models" => run_auth_models()
    other => fail("unhandled auth subcommand: \{other}")
  }
}
