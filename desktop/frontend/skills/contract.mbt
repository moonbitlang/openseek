// The boundary between the application root and the Skills page. The page
// owns selection, catalog, filters, actions and notices. The root supplies
// availability and the installed contents shared with the Composer.

///|
/// The skills library the page acts on: a selected device's engine library,
/// or the signed-in account's Cloud library. Every request the page issues
/// carries it, and every reply is fenced against it, so a result that outlived
/// a switch — to another device, another account, or between the two — is
/// dropped instead of being applied to another library.
#derive(Eq)
pub(all) enum Library {
  Host(@interop.ChannelId)
  Cloud(@cloud_client.Access)
}

///|
/// A stable key for DOM identity and the preview cache. A Cloud library is
/// keyed by its account epoch, so another account's documents never match.
fn Library::key(self : Library) -> String {
  match self {
    Host(channel) => "host:\{channel.uri_authority()}"
    Cloud(access) => "cloud:\{access.epoch}"
  }
}

///|
/// The root-owned facts the page draws against. Each choice names a specific
/// device's library or the account's Cloud library.
/// `locale` renders request failures the page reports.
#derive(Eq)
pub(all) struct Input {
  library : Library
  installed : Array[Installation]
  available_skills : Array[Skill[RegistryRef]]
  catalog_error : String?
  refreshing : Bool
  choices : Array[@select.Choice[Library]]
  locale : @i18n.Locale
}

///|
pub fn Input::available(self : Input) -> Bool {
  self.choices.any(choice => choice.value == self.library && choice.available)
}

///|
fn Input::selector(self : Input) -> @select.Input[Library] {
  {
    label: ui(self.locale, Library),
    selected: self.library,
    choices: self.choices,
  }
}

///|
/// The root owns installed snapshots and routes committed changes to the
/// matching library even when the user has switched to another page.
#derive(Eq)
pub enum Outcome {
  LibraryChanged(library~ : Library, change~ : Change)
  LibrarySelected(Library)
  LibraryRefresh(Library)
}
