///|
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct Repository {
  full_name : String
  owner : String
  owner_type : String
  default_branch : String
}

///|
#derive(ToJson, FromJson)
pub(all) struct RepositoryPage {
  connected : Bool
  authorize_url : String
  repos : Array[Repository]
  has_more : Bool
  login : String?
  partial : Bool
  sso_url : String?
}

///|
#derive(ToJson, FromJson)
pub(all) struct BranchPage {
  branches : Array[String]
  has_more : Bool
}

///|
pub fn valid_repository_name(repo : String) -> Bool {
  guard repo.split("/").to_array() is [owner, name] else { return false }
  fn alnum(c : Char) -> Bool {
    c.is_ascii_alphabetic() || c.is_ascii_digit()
  }
  !owner.is_empty() &&
  owner.length() <= 39 &&
  !owner.has_prefix("-") &&
  owner.iter().all(c => alnum(c) || c == '-') &&
  !name.is_empty() &&
  name.length() <= 100 &&
  name != "." &&
  name != ".." &&
  name.iter().all(c => alnum(c) || c == '-' || c == '_' || c == '.')
}
