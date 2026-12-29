///|
fn Model::skills_library_choices(
  self : Model,
) -> Array[@select.Choice[@skills.Library]] {
  self.source_choices(
    self.cloud_skills_access().map(access => @skills.Cloud(access)),
    channel => @skills.Host(channel),
  )
}

///|
#derive(Eq)
priv struct SkillSnapshot {
  library : @skills.Library
  items : Array[@skills.Installation]
  available_skills : Array[@skills.Skill[@skills.RegistryRef]]
  catalog_error : String?
  builtin_errors : Array[@protocol.BuiltinSkillError]
}

///|
/// Commits arriving while a snapshot is in flight must survive its delivery.
/// Only the newest read of each library owns a buffer, released on completion.
#derive(Eq)
priv struct SkillRead {
  generation : Int32
  library : @skills.Library
  changes : Array[@skills.Change]
}

///|
fn Model::skill_snapshot(
  self : Model,
  library : @skills.Library,
) -> SkillSnapshot? {
  self.skill_snapshots.iter().find_first(s => s.library == library)
}

///|
fn Model::skill_items(
  self : Model,
  library : @skills.Library,
) -> Array[@skills.Installation] {
  self.skill_snapshot(library).map_or([], s => s.items)
}

///|
fn Model::composer_skills(
  self : Model,
  library : @skills.Library,
) -> Array[@skills.Installation] {
  self.skills.effective_installed(library, self.skill_items(library))
}

///|
fn Model::retain_skill_libraries(self : Model) -> Model {
  let libraries = self.skills_library_choices().map(choice => choice.value)
  {
    ..self,
    skill_snapshots: self.skill_snapshots.filter(s => {
      libraries.contains(s.library)
    }),
    skill_reads: self.skill_reads.filter(r => libraries.contains(r.library)),
    skills: self.skills.retain_libraries(libraries),
  }
}

///|
fn Model::read_skills(
  self : Model,
  dispatch : @cmd.Emit[Msg],
  library : @skills.Library,
  refresh~ : Bool = false,
) -> (@cmd.Cmd, Model) {
  let generation = self.skill_read_generation + 1
  let reads = self.skill_reads.filter(read => read.library != library)
  reads.push({ generation, library, changes: [], })
  let locale = self.locale
  let command = @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      let msg : Msg = try {
        let inventory = @skills.inventory(library, refresh~, locale~)
        let items = inventory.installed.map(@skills.installation)
        SkillsReadDone(
          generation,
          Ok({
            library,
            items,
            available_skills: inventory.available.map(@skills.market_skill),
            builtin_errors: inventory.builtin_errors,
            catalog_error: inventory.catalog_error,
          }),
        )
      } catch {
        @cloud_client.RequestError(Unauthorized) if library is Cloud(access) =>
          CloudSkillsExpired(access)
        @cloud_client.RequestError(failure) =>
          SkillsReadDone(generation, Err(failure.text(locale)))
        @skills.SkillReplyError::SkillReplyError(message) =>
          SkillsReadDone(generation, Err(message))
        error =>
          SkillsReadDone(
            generation,
            Err(
              match library {
                Cloud(_) => @cloud_client.Unreachable.text(locale)
                Host(_) => @interop.bridge_error_text(error)
              },
            ),
          )
      }
      scheduler.add(dispatch(msg))
    })
    |> ignore
  })
  (command, { ..self, skill_read_generation: generation, skill_reads: reads, })
}

///|
fn Model::warm_skills(
  self : Model,
  dispatch : @cmd.Emit[Msg],
  library : @skills.Library,
  reconnect~ : Bool = false,
) -> (@cmd.Cmd, Model) {
  if !reconnect &&
    (
      self.skill_snapshot(library) is Some(_) ||
      self.skill_reads.any(r => r.library == library)
    ) {
    return (@cmd.none, self)
  }
  self.read_skills(dispatch, library)
}

///|
fn Model::skill_error(
  self : Model,
  library : @skills.Library,
  message : String,
) -> Model {
  if self.skills_input().library == library {
    { ..self, skills: self.skills.with_library_error(message), }
  } else {
    self
  }
}

///|
fn Model::finish_skill_read(
  self : Model,
  dispatch : @cmd.Emit[Msg],
  generation : Int32,
  result : Result[SkillSnapshot, String],
) -> (@cmd.Cmd, Model) {
  guard self.skill_reads
    .iter()
    .find_first(read => read.generation == generation)
    is Some(read) else {
    return (@cmd.none, self)
  }
  let model = {
    ..self,
    skill_reads: self.skill_reads.filter(r => r.generation != generation),
  }
  let library = read.library
  guard model.skills_library_choices().any(c => c.value == library) else {
    return (@cmd.none, model)
  }
  let snapshot = match result {
    Ok(snapshot) => snapshot
    Err(message) => return (@cmd.none, model.skill_error(library, message))
  }
  let snapshots = model.skill_snapshots.filter(s => s.library != library)
  snapshots.push(
    read.changes.fold(init=snapshot, (current, change) => {
      current.apply(change, replay=true)
    }),
  )
  let model = { ..model, skill_snapshots: snapshots, }
  guard model.skills_input().library == library else {
    return (@cmd.none, model)
  }
  let skills = model.skills.with_library_loaded(
    library,
    snapshot.builtin_errors,
  )
  sync_skill_preview(dispatch, { ..model, skills, })
}

///|
fn sync_skill_preview(
  dispatch : @cmd.Emit[Msg],
  model : Model,
) -> (@cmd.Cmd, Model) {
  let (cmd, skills) = model.skills.sync_library(
    dispatch.map(msg => Skills(msg)),
    model.skills_input(),
  )
  (cmd, { ..model, skills, })
}

///|
fn SkillSnapshot::apply(
  self : SkillSnapshot,
  change : @skills.Change,
  replay~ : Bool = false,
) -> SkillSnapshot {
  let (items, available_skills) = change.merge(
    self.items,
    self.available_skills,
    replay~,
  )
  { ..self, items, available_skills, }
}

///|
fn Model::apply_skill_change(
  self : Model,
  dispatch : @cmd.Emit[Msg],
  library : @skills.Library,
  change : @skills.Change,
) -> (@cmd.Cmd, Model) {
  let reads = self.skill_reads.map(read => {
    guard read.library == library else { return read }
    let changes = read.changes.copy()
    changes.push(change)
    { ..read, changes, }
  })
  let snapshots = self.skill_snapshots.map(snapshot => {
    guard snapshot.library == library else { return snapshot }
    snapshot.apply(change)
  })
  let model = { ..self, skill_reads: reads, skill_snapshots: snapshots, }
  guard !(change is EnabledChanged(..)) &&
    model.skills_input().library == library else {
    return (@cmd.none, model)
  }
  sync_skill_preview(dispatch, model)
}

///|
fn open_skills_library(
  dispatch : @cmd.Emit[Msg],
  model : Model,
) -> (@cmd.Cmd, Model) {
  let input = model.skills_input()
  let emit = dispatch.map(msg => Skills(msg))
  let (_, skills, _) = model.skills.handle(emit, @skills.BackToList, input)
  let model = { ..model, skills: skills.opening(input), }
  if model.skill_snapshot(input.library) is Some(snapshot) {
    let skills = model.skills.with_library_loaded(
      input.library,
      snapshot.builtin_errors,
    )
    return (@cmd.none, { ..model, skills, })
  }
  guard input.available() else { return (@cmd.none, model) }
  model.warm_skills(dispatch, input.library)
}
