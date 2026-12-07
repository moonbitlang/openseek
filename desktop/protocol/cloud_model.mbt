///|
#derive(ToJson, FromJson)
pub(all) struct CloudModelRequest {
  account : String
  session : String
  domestic : Bool
  repair : Bool
  provider : String
  model : String
  body : Json
}

///|
#derive(ToJson, FromJson)
pub(all) struct CloudModelReply {
  status : Int32
  body : String
}
