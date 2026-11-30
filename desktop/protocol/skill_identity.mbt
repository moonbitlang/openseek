///|
/// A registry skill's `owner/name`, independent of version.
#derive(Debug, Eq)
pub(all) struct RegistrySkillIdentity {
  module_name : String
}

///|
pub impl FromJson for RegistrySkillIdentity with fn from_json(json, path) {
  let object = JsonObject::decode(json, path, "RegistrySkillIdentity")
  { module_name: object.required_string("module_name"), }
}

///|
pub impl ToJson for RegistrySkillIdentity with fn to_json(self) {
  { "module_name": self.module_name }
}

///|
pub extend RegistrySkillIdentity with Debug::{to_repr}

///|
pub extend RegistrySkillIdentity with Eq::{equal, not_equal}

///|
pub extend RegistrySkillIdentity with FromJson::{from_json}

///|
pub extend RegistrySkillIdentity with ToJson::{to_json}
