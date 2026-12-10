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
