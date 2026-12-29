///|
#derive(Eq, Debug)
pub(all) struct SkillInventoryQuery {
  refresh : Bool
}

///|
pub impl ToJson for SkillInventoryQuery with fn to_json(self) {
  { "refresh": self.refresh }
}

///|
pub impl FromJson for SkillInventoryQuery with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "SkillInventoryQuery")
  { refresh: object.required_bool("refresh"), }
}

///|
#derive(Eq, Debug)
pub(all) enum SkillManagement {
  Fixed
  ToggleOnly
  Manageable
}

///|
pub impl ToJson for SkillManagement with fn to_json(self) {
  match self {
    Fixed => "fixed"
    ToggleOnly => "toggle"
    Manageable => "manage"
  }
}

///|
pub impl FromJson for SkillManagement with fn from_json(json, path) {
  match json {
    String("fixed") => Fixed
    String("toggle") => ToggleOnly
    String("manage") => Manageable
    _ => raise JsonDecodeError((path, "expected fixed, toggle or manage"))
  }
}

///|
#derive(Eq, Debug)
pub(all) struct SkillListing {
  item : InstalledSkill
  management : SkillManagement
  market : MarketSkill?
  installed_version : String?
  can_update : Bool
}

///|
pub extend SkillListing with ToJson::{to_json}

///|
pub impl ToJson for SkillListing with fn to_json(self) {
  let fields : Map[String, Json] = {
    "item": self.item.to_json(),
    "management": Json(self.management),
    "can_update": Json(self.can_update),
  }
  if self.market is Some(market) {
    fields["market"] = market.to_json()
  }
  if self.installed_version is Some(version) {
    fields["installed_version"] = Json(version)
  }
  Json(fields)
}

///|
pub impl FromJson for SkillListing with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "SkillListing")
  {
    item: @json.from_json(
      object.required_json("item"),
      path=path.add_key("item"),
    ),
    management: @json.from_json(
      object.required_json("management"),
      path=path.add_key("management"),
    ),
    market: object
    .optional_json("market")
    .map(value => @json.from_json(value, path=path.add_key("market"))),
    installed_version: object.optional_string("installed_version"),
    can_update: object.required_bool("can_update"),
  }
}

///|
#derive(Eq, Debug)
pub(all) struct SkillInventory {
  installed : Array[SkillListing]
  available : Array[MarketSkill]
  builtin_errors : Array[BuiltinSkillError]
  catalog_error : String?
}

///|
pub impl ToJson for SkillInventory with fn to_json(self) {
  let fields : Map[String, Json] = {
    "installed": Json(self.installed),
    "available": Json(self.available),
    "builtin_errors": Json(self.builtin_errors),
  }
  if self.catalog_error is Some(message) {
    fields["catalog_error"] = Json(message)
  }
  Json(fields)
}

///|
pub impl FromJson for SkillInventory with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "SkillInventory")
  {
    installed: @json.from_json(
      object.required_json("installed"),
      path=path.add_key("installed"),
    ),
    available: @json.from_json(
      object.required_json("available"),
      path=path.add_key("available"),
    ),
    builtin_errors: @json.from_json(
      object.required_json("builtin_errors"),
      path=path.add_key("builtin_errors"),
    ),
    catalog_error: object.optional_string("catalog_error"),
  }
}

///|
#derive(Eq, Debug)
pub(all) enum SkillInventoryReply {
  Inventory(SkillInventory)
  InventoryError(String)
}

///|
pub extend SkillInventoryReply with ToJson::{to_json}

///|
pub impl ToJson for SkillInventoryReply with fn to_json(self) {
  match self {
    Inventory(value) => Json(value)
    InventoryError(message) => { "error": message }
  }
}

///|
pub impl FromJson for SkillInventoryReply with fn from_json(json, path) {
  match json {
    { "error": error, .. } =>
      InventoryError(@json.from_json(error, path=path.add_key("error")))
    _ => Inventory(@json.from_json(json, path~))
  }
}

///|
#derive(Eq, Debug)
pub(all) enum SkillListingReply {
  Listed(SkillListing)
  ListingError(String)
}

///|
pub extend SkillListingReply with ToJson::{to_json}

///|
pub impl ToJson for SkillListingReply with fn to_json(self) {
  match self {
    Listed(value) => { "installed": value.to_json() }
    ListingError(message) => { "error": message }
  }
}

///|
pub impl FromJson for SkillListingReply with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "SkillListingReply")
  if object.fields.contains("error") {
    ListingError(object.required_string("error"))
  } else {
    Listed(
      @json.from_json(
        object.required_json("installed"),
        path=path.add_key("installed"),
      ),
    )
  }
}
