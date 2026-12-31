///|
/// Only the description crosses the bridge. Handlers including library,
/// account, device and session identities stay in the owning component.
pub struct Form[A] {
  items : Array[Json]
  priv actions : Map[String, A]
  priv edits : Map[String, (String) -> A]
}

///|
pub fn[A] Form::new() -> Form[A] {
  { items: [], actions: Map([]), edits: Map([]), }
}

///|
pub fn[A] Form::resolve(self : Form[A], id : String, value : String?) -> A? {
  match value {
    None => self.actions.get(id)
    Some(text) => self.edits.get(id).map(edit => edit(text))
  }
}

///|
pub fn[A, B] Form::map(self : Form[A], f : (A) -> B) -> Form[B] {
  let actions : Map[String, B] = Map([])
  let edits : Map[String, (String) -> B] = Map([])
  for id, msg in self.actions {
    actions[id] = f(msg)
  }
  for id, edit in self.edits {
    edits[id] = value => f(edit(value))
  }
  { items: self.items, actions, edits, }
}

///|
pub fn[A] Form::section(self : Form[A], title : String) -> Unit {
  self.items.push({ "kind": "section", "title": title })
}

///|
pub fn[A] Form::navigation(
  self : Form[A],
  title : String,
  close : String,
  action : A,
  enabled~ : Bool = true,
) -> Unit {
  self.items.push({
    "kind": "navigation",
    "title": title,
    "close": self.control("close", close, action, enabled~),
  })
}

///|
pub fn[A] Form::text(
  self : Form[A],
  title : String,
  detail~ : String = "",
  error~ : Bool = false,
) -> Unit {
  self.items.push({
    "kind": "text",
    "title": title,
    "detail": detail,
    "error": error,
  })
}

///|
pub fn[A] Form::control(
  self : Form[A],
  id : String,
  label : String,
  action : A,
  enabled~ : Bool = true,
  danger~ : Bool = false,
  selected~ : Bool = false,
  badge~ : String = "",
) -> Json {
  if enabled {
    self.actions[id] = action
  }
  let kind = if danger { "destructive" } else { "button" }
  let fields : Map[String, Json] = {
    "id": Json::string(id),
    "label": Json::string(label),
    "enabled": Json::boolean(enabled),
    "kind": Json::string(kind),
  }
  if selected {
    fields["selected"] = Json::boolean(true)
  }
  if !badge.is_empty() {
    fields["badge"] = Json::string(badge)
  }
  Json::object(fields)
}

///|
pub fn[A] Form::button_item(
  self : Form[A],
  id : String,
  title : String,
  action : A,
  enabled~ : Bool = true,
  danger~ : Bool = false,
  detail~ : String = "",
) -> Json {
  if enabled {
    self.actions[id] = action
  }
  {
    "kind": "button",
    "id": id,
    "title": title,
    "detail": detail,
    "enabled": enabled,
    "danger": danger,
  }
}

///|
pub fn[A] Form::button(
  self : Form[A],
  id : String,
  title : String,
  action : A,
  enabled~ : Bool = true,
  danger~ : Bool = false,
  detail~ : String = "",
) -> Unit {
  self.items.push(
    self.button_item(id, title, action, enabled~, danger~, detail~),
  )
}

///|
pub fn[A] Form::toggle(
  self : Form[A],
  id : String,
  title : String,
  on : Bool,
  action : A,
  enabled~ : Bool = true,
  detail~ : String = "",
) -> Unit {
  if enabled {
    self.actions[id] = action
  }
  self.items.push({
    "kind": "toggle",
    "id": id,
    "title": title,
    "detail": detail,
    "enabled": enabled,
    "on": on,
  })
}

///|
pub fn[A] Form::register_edit(
  self : Form[A],
  id : String,
  edit : (String) -> A,
) -> Unit {
  self.edits[id] = edit
}

///|
pub fn[A] Form::field(
  self : Form[A],
  id : String,
  title : String,
  value : String,
  edit : (String) -> A,
  input~ : String = "text",
  enabled~ : Bool = true,
  detail~ : String = "",
) -> Unit {
  if enabled {
    self.edits[id] = edit
  }
  let row : Map[String, Json] = {
    "kind": "field",
    "id": id,
    "title": title,
    "detail": detail,
    "input": input,
    "enabled": enabled,
  }
  // A host can clear its local buffer after Save without receiving a credential.
  if input == "password" {
    row["hasValue"] = Json::boolean(!value.is_empty())
  } else {
    row["value"] = Json::string(value)
  }
  self.items.push(Json::object(row))
}

///|
pub fn[A] Form::picker(
  self : Form[A],
  id : String,
  title : String,
  selected : String,
  options : Array[(String, String)],
  change : (String) -> A,
  enabled~ : Bool = true,
  detail~ : String = "",
) -> Unit {
  self.picker_options(
    id,
    title,
    options
    .iter()
    .map(option => {
      let (value, label) = option
      { key: value, label, selected: selected == value, value, }
    }),
    change,
    enabled~,
    detail~,
  )
}

///|
pub(all) struct PickerOption[T] {
  key : String
  label : String
  selected : Bool
  value : T
}

///|
pub fn[A, T] Form::picker_options(
  self : Form[A],
  id : String,
  title : String,
  options : Iter[PickerOption[T]],
  change : (T) -> A,
  enabled~ : Bool = true,
  detail~ : String = "",
) -> Unit {
  let choices : Array[Json] = []
  for option in options {
    let key = id + ":" + option.key
    if enabled {
      self.actions[key] = change(option.value)
    }
    choices.push({
      "id": key,
      "label": option.label,
      "selected": option.selected,
    })
  }
  self.items.push({
    "kind": "picker",
    "id": id,
    "title": title,
    "detail": detail,
    "enabled": enabled,
    "options": choices,
  })
}
