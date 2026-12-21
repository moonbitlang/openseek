///|
/// Each opening captures its source and advances a generation. Late replies
/// from a dismissed dialog cannot overwrite a later conversation's dialog.
#derive(Eq)
struct Model {
  id_prefix : String
  generation : Int32
  visible : Bool
  content : Content?
}

///|
#derive(Eq)
priv enum Source {
  Host(@interop.ChannelId, @protocol.SessionExportPayload)
  Cloud(session~ : String)
  File(FileSource)
}

///|
#derive(Eq, Debug)
pub(all) enum FileSource {
  HostFile(@interop.ChannelId, @protocol.ReadFilePayload)
  CloudFile(
    account~ : String,
    session~ : String,
    path~ : String,
    scope~ : @protocol.CloudFileScope,
  )
}

///|
#derive(Eq)
priv struct Content {
  source : Source
  operation : Operation
  // A completed link survives subsequent downloads and their errors.
  publication : Publication?
}

///|
#derive(Eq)
priv enum Operation {
  Ready
  Downloading
  Sharing(@protocol.ShareProgress)
  SigningIn
  SignInRequired
  SignInFailed(@account_failure.Failure)
  Saved(path~ : String?, opened~ : Bool)
  Failed(Failure)
}

///|
/// A picker can confirm a save without disclosing the destination.
pub(all) enum DownloadResult {
  Saved(path~ : String?, opened~ : Bool)
  Cancelled
  Failed(Failure)
}

///|
#derive(Eq)
priv struct Publication {
  url : String
  copy : CopyState
}

///|
#derive(Eq)
priv enum CopyState {
  Available
  Copied
  Failed(String)
}

///|
pub(all) enum Msg {
  Close
  Download
  Share
  SignIn
  Downloaded(generation~ : Int32, DownloadResult)
  Progress(@protocol.SessionShareProgress)
  HostProgress(@interop.ChannelId, @protocol.SessionShareProgress)
  Published(generation~ : Int32, Result[@protocol.SessionShareReply, Failure])
  SignedIn(generation~ : Int32, Result[Unit, @account_failure.Failure])
  ClipboardFinished(generation~ : Int32, Result[Unit, String])
}

///|
/// The opening a reply belongs to; user actions always target the current one.
fn Msg::generation(self : Msg) -> Int32? {
  match self {
    Downloaded(generation~, _)
    | Published(generation~, _)
    | SignedIn(generation~, _)
    | ClipboardFinished(generation~, _) => Some(generation)
    Progress(payload) | HostProgress(_, payload) => Some(payload.generation)
    Close | Download | Share | SignIn => None
  }
}

///|
pub fn Model::Model(id_prefix~ : String = "conversation-export") -> Model {
  { id_prefix, generation: 0, visible: false, content: None, }
}

///|
fn Model::next_generation(self : Model) -> Model {
  self.retire_save()
  { ..self, generation: self.generation + 1, }
}

///|
pub fn Model::open(
  self : Model,
  source : @protocol.SessionExportPayload,
  channel~ : @interop.ChannelId = Local,
) -> (@cmd.Cmd, Model) {
  (
    @mobile_shell.show_transfer("\{self.id_prefix}-dialog"),
    {
      ..self.next_generation(),
      visible: true,
      content: Some({
        source: Host(channel, source),
        operation: Ready,
        publication: None,
      }),
    },
  )
}

///|
fn Operation::busy(self : Operation) -> Bool {
  self is (Downloading | Sharing(_) | SigningIn)
}

///|
fn Model::showing(self : Model, content : Content) -> Model {
  { ..self, content: Some(content), }
}

///|
pub fn Model::update(
  self : Model,
  emit : @cmd.Emit[Msg],
  msg : Msg,
  account? : @protocol.AccountSession,
  desktop~ : Bool = true,
  allow_share~ : Bool = true,
  sign_in~ : @cmd.Cmd = @cmd.none,
) -> (@cmd.Cmd, Model) {
  guard self.content is Some(content) else { return (@cmd.none, self) }
  if msg.generation() is Some(generation) && generation != self.generation {
    return (@cmd.none, self)
  }
  let msg = match msg {
    HostProgress(channel, payload) =>
      match content.source {
        Host(owner, _) if owner == channel => Progress(payload)
        _ => return (@cmd.none, self)
      }
    _ => msg
  }
  let busy = content.operation.busy()
  match msg {
    Close => {
      // A browser sign-in this dialog started must not outlive it: the host
      // refuses a second auth.connect while one is still waiting.
      let close = @mobile_shell.close_transfer("\{self.id_prefix}-dialog")
      let cmd = if desktop && content.operation is SigningIn {
        @cmd.batch([close, cancel_sign_in()])
      } else {
        close
      }
      if self.file_pending() {
        (cmd, { ..self, visible: false, })
      } else {
        (cmd, { ..self.next_generation(), visible: false, content: None, })
      }
    }
    Download if !busy && !(content.source is File(_)) => {
      let next = self.next_generation()
      (
        next.download(emit, content.source, account, desktop~),
        next.showing({ ..content, operation: Downloading, }),
      )
    }
    Share if allow_share && !busy && content.publication is None =>
      if content.source
        is (Host(Remote("host"), _) | File(HostFile(Remote("host"), _))) {
        (
          @cmd.none,
          self.showing({
            ..content,
            operation: Failed(
              if content.source is File(_) {
                LocalFileSharingUnavailable
              } else {
                LocalConversationSharingUnavailable
              },
            ),
          }),
        )
      } else {
        match account {
          Some(account) => {
            let next = self.next_generation()
            (
              next.share(emit, content.source, account, desktop~),
              next.showing({ ..content, operation: Sharing(Preparing), }),
            )
          }
          None =>
            (@cmd.none, self.showing({ ..content, operation: SignInRequired, }))
        }
      }
    SignIn if content.operation is (SignInRequired | SignInFailed(_)) =>
      (sign_in, self.showing({ ..content, operation: SigningIn, }))
    Downloaded(result, ..) if content.operation is Downloading => {
      let operation : Operation = match result {
        Saved(path~, opened~) => Saved(path~, opened~)
        Cancelled => Ready
        Failed(failure) => Failed(failure)
      }
      (@cmd.none, self.showing({ ..content, operation, }))
    }
    Progress(payload) if content.operation is Sharing(_) =>
      (
        @cmd.none,
        self.showing({ ..content, operation: Sharing(payload.progress), }),
      )
    Published(reply, ..) if content.operation is Sharing(_) => {
      let content = match reply {
        Ok(Shared(url~)) =>
          {
            ..content,
            operation: Ready,
            publication: Some({ url, copy: Available, }),
          }
        Ok(SignInRequired) => { ..content, operation: SignInRequired, }
        Ok(@protocol.Failed(message~)) =>
          { ..content, operation: Failed(Diagnostic(message)), }
        Err(failure) => { ..content, operation: Failed(failure), }
      }
      (@cmd.none, self.showing(content))
    }
    SignedIn(result, ..) if content.operation is SigningIn => {
      let operation = match result {
        Ok(_) => Ready
        // Keep the command's diagnostic while retaining the sign-in retry action.
        Err(message) => SignInFailed(message)
      }
      (@cmd.none, self.showing({ ..content, operation, }))
    }
    ClipboardFinished(result, ..) if content.publication is Some(publication) => {
      let copy = match result {
        Ok(_) => Copied
        Err(message) => Failed(message)
      }
      (
        @cmd.none,
        self.showing({ ..content, publication: Some({ ..publication, copy, }), }),
      )
    }
    _ => (@cmd.none, self)
  }
}

///|
/// Native browser panels must hide while this modal owns the screen.
pub fn Model::is_open(self : Model) -> Bool {
  self.visible
}

///|
pub fn Model::open_cloud(self : Model, session~ : String) -> (@cmd.Cmd, Model) {
  (
    @mobile_shell.show_transfer("\{self.id_prefix}-dialog"),
    {
      ..self.next_generation(),
      visible: true,
      content: Some({
        source: Cloud(session~),
        operation: Ready,
        publication: None,
      }),
    },
  )
}

///|
/// Login returns to confirmation; an account change retires every pending
/// export reply and published link from the old account.
pub fn Model::account_changed(
  self : Model,
  result : Result[Unit, @account_failure.Failure],
) -> (@cmd.Cmd, Model) {
  if self.content is Some({ operation: SigningIn, .. }) {
    self.update(_ => @cmd.none, SignedIn(generation=self.generation, result))
  } else if result is Ok(_) &&
    self.content is Some({ source: Host(_, _), operation: SignInRequired, .. }) {
    (@cmd.none, self.next_generation())
  } else if result is Ok(_) {
    (
      @mobile_shell.close_transfer("\{self.id_prefix}-dialog"),
      { ..self.next_generation(), visible: false, content: None, },
    )
  } else {
    (@cmd.none, self)
  }
}

///|
pub fn Model::account_expired(self : Model, msg : Msg) -> Bool {
  self.content is Some({ operation: Sharing(_) | Downloading, .. }) &&
  msg is Published(generation~, Ok(@protocol.SignInRequired)) &&
  generation == self.generation
}

///|
fn Model::file_pending(self : Model) -> Bool {
  self.content is Some({ source: File(_), operation: Sharing(_), .. })
}

///|
fn Model::reopen(self : Model) -> (@cmd.Cmd, Model) {
  (
    @mobile_shell.show_transfer("\{self.id_prefix}-dialog"),
    { ..self, visible: true, },
  )
}

///|
pub fn Model::open_file(self : Model, source : FileSource) -> (@cmd.Cmd, Model) {
  if self.file_pending() ||
    (
      !self.visible &&
      self.content is Some({ source: File(previous), .. }) &&
      previous == source
    ) {
    return self.reopen()
  }
  (
    @mobile_shell.show_transfer("\{self.id_prefix}-dialog"),
    {
      ..self.next_generation(),
      visible: true,
      content: Some({
        source: File(source),
        operation: Ready,
        publication: None,
      }),
    },
  )
}
