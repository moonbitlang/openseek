// The page's transport: browsing the mooncakes.io registry and changing a
// skills library. A host library is reached through the engine-host bridge,
// the Cloud library over the account's Cloud API; both answer with the same
// skill replies, and each request settles as one `Msg`.

///|
/// Best effort: a rejected clipboard write (no permission, no API) is not
/// worth a message, so neither outcome maps back into update.
fn copy_content(content : String) -> @cmd.Cmd {
  @clipboard.copy(@clipboard.Text(content))
}

///|
/// The message for a request that did not produce a reply.
fn request_error_text(error : Error, locale : @i18n.Locale) -> String {
  match error {
    @cloud_client.RequestError(failure) => failure.text(locale)
    error => @interop.bridge_error_text(error)
  }
}

///|
fn install_payload(item : Skill[RegistryRef]) -> @protocol.InstallSkillPayload {
  { module_name: item.registry.module_name, version: item.registry.version, }
}

///|
async fn content_reply(
  library : Library,
  target : PreviewTarget,
) -> @protocol.SkillContentReply {
  match (library, target) {
    (Host(channel), Market(item)) =>
      @interop.bridge_request(
        channel,
        @commands.skills_content,
        install_payload(item),
      )
    (Host(channel), Installed(item)) =>
      @interop.bridge_request(channel, @commands.skills_installed_content, {
        id: item.id,
      })
    (Cloud(access), Market(item)) =>
      @cloud_client.skills_content(access.token, install_payload(item))
    (Cloud(access), Installed(item)) =>
      @cloud_client.skills_installed_content(access.token, item.id)
  }
}

///|
async fn install_reply(
  library : Library,
  item : Skill[RegistryRef],
) -> @protocol.SkillListingReply {
  match library {
    Host(channel) =>
      @interop.bridge_request(
        channel,
        @commands.skills_install,
        install_payload(item),
      )
    Cloud(access) => @cloud_client.skills_install(access, install_payload(item))
  }
}

///|
async fn uninstall_reply(
  library : Library,
  id : String,
) -> @protocol.UninstallSkillReply {
  match library {
    Host(channel) =>
      @interop.bridge_request(channel, @commands.skills_uninstall, { id, })
    Cloud(access) => @cloud_client.skills_uninstall(access.token, id)
  }
}

///|
async fn set_enabled_reply(
  library : Library,
  payload : @protocol.SetSkillEnabledPayload,
) -> @protocol.SetSkillEnabledReply {
  match library {
    Host(channel) =>
      @interop.bridge_request(channel, @commands.skills_set_enabled, payload)
    Cloud(access) => @cloud_client.skills_set_enabled(access.token, payload)
  }
}

///|
pub async fn inventory(
  library : Library,
  refresh~ : Bool,
  locale~ : @i18n.Locale,
) -> @protocol.SkillInventory {
  let reply = match library {
    Host(channel) =>
      @interop.bridge_request(channel, @commands.skills_inventory, { refresh, })
    Cloud(access) => @cloud_client.skills_inventory(access, refresh~, locale~)
  }
  match reply {
    Inventory(inventory) => inventory
    InventoryError(message) => raise @skill_store.SkillReplyError(message)
  }
}

///|
fn fetch_content(
  emit : @cmd.Emit[Msg],
  library : Library,
  locale : @i18n.Locale,
  request : Int32,
  target : PreviewTarget,
) -> @cmd.Cmd {
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      let reply = content_reply(library, target) catch {
        error => {
          scheduler.add(
            emit(
              PreviewFailed(
                library~,
                request~,
                target~,
                message=request_error_text(error, locale),
              ),
            ),
          )
          return
        }
      }
      let msg = match reply {
        SkillContent(content) =>
          PreviewLoaded(library~, request~, target~, content~)
        SkillContentError(message) =>
          PreviewFailed(library~, request~, target~, message~)
      }
      scheduler.add(emit(msg))
    })
    |> ignore
  })
}

///|
/// Run one library-changing action and settle it as `ActionDone`.
fn library_action(
  emit : @cmd.Emit[Msg],
  locale : @i18n.Locale,
  request : Int32,
  run : async () -> Result[Change, String],
) -> @cmd.Cmd {
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      let result = run() catch {
        error => Err(request_error_text(error, locale))
      }
      scheduler.add(emit(ActionDone(request~, result~)))
    })
    |> ignore
  })
}

///|
/// Install a catalog entry, including replacing an installed registry skill.
fn install(
  emit : @cmd.Emit[Msg],
  library : Library,
  locale : @i18n.Locale,
  item : Skill[RegistryRef],
  request : Int32,
) -> @cmd.Cmd {
  library_action(emit, locale, request, async fn() {
    match install_reply(library, item) {
      Listed(entry) => Ok(Upsert(installation(entry)))
      ListingError(message) => Err(message)
    }
  })
}

///|
/// Remove one registry-installed skill from the library. The pending
/// operation retains its source after the library entry disappears.
fn uninstall(
  emit : @cmd.Emit[Msg],
  library : Library,
  locale : @i18n.Locale,
  id : String,
  request : Int32,
) -> @cmd.Cmd {
  library_action(emit, locale, request, async fn() {
    match uninstall_reply(library, id) {
      SkillUninstalled => Ok(Removed(id))
      SkillUninstallError(message) => Err(message)
    }
  })
}

///|
fn set_enabled(
  emit : @cmd.Emit[Msg],
  library : Library,
  locale : @i18n.Locale,
  payload : @protocol.SetSkillEnabledPayload,
  request : Int32,
) -> @cmd.Cmd {
  library_action(emit, locale, request, async fn() {
    match set_enabled_reply(library, payload) {
      SkillEnabledSet =>
        Ok(EnabledChanged(id=payload.id, enabled=payload.enabled))
      SkillEnabledError(message) => Err(message)
    }
  })
}
