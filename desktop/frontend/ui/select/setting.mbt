///|
#derive(Eq)
pub(all) struct SettingOption {
  value : String
  label : String
}

///|
/// Only the key is exposed to the DOM. The value can include account access.
#derive(Eq)
pub(all) struct Choice[T] {
  value : T
  key : String
  label : String
  available : Bool
}

///|
#derive(Eq)
pub(all) struct Input[T] {
  label : String
  selected : T
  choices : Array[Choice[T]]
}

///|
pub fn[T : Eq, M] Input::picker(
  self : Input[T],
  form : @mobile_shell.Form[M],
  id : String,
  choose : (T) -> M,
  enabled? : Bool,
) -> Unit {
  let options = self.choices.filter(c => c.available || c.value == self.selected)
  form.picker_options(
    id,
    self.label,
    options
    .iter()
    .map(c => {
      key: c.key,
      label: c.label,
      selected: c.value == self.selected,
      value: c.value,
    }),
    choose,
    enabled=enabled.unwrap_or(options.length() > 1),
  )
}

///|
pub fn Input::setting(
  label : String,
  selected : String,
  options : Array[SettingOption],
  disabled~ : Bool = false,
) -> Input[String] {
  {
    label,
    selected,
    choices: options.map(o => {
      value: o.value,
      key: o.value,
      label: o.label,
      available: !disabled,
    }),
  }
}

///|
fn[T : Eq] Input::render(
  self : Input[T],
  id~ : String,
  class? : String,
  change : @cmd.Emit[String],
) -> @rabbita.Val[@html.Html] {
  let selected = self.choices.iter().find_first(c => c.value == self.selected)
  let disabled = self.choices.all(c => !c.available)
  @rui.select(
    id~,
    class=match class {
      Some(extra) => "setting-select \{extra}"
      None => "setting-select"
    },
    options=self.choices.map(c => {
      // RUI discards a disabled default option. Lock the whole control instead
      // when no choice is available, preserving its selected value.
      @rui.select_option(
        value=c.key,
        label=c.label,
        disabled=!disabled && !c.available,
      )
    }),
    default_value?=selected.map(c => c.key),
    placeholder=selected.map_or(self.label, c => c.label),
    disabled~,
    on_value_change=change,
    render=scope => {
      @html.fragment([
        @rui.select_trigger(
          scope~,
          id~,
          aria_label=self.label,
          title=self.label,
          class="setting-select-button field-surface",
          attrs=@html.Attrs::build().data_set("focus-owner", ""),
        ),
        @rui.select_content(
          scope~,
          class="menu-surface",
          attrs=@html.Attrs::build().aria_label(self.label),
          self.choices.map(c => {
            @rui.select_item(
              scope~,
              value=c.key,
              title=c.label,
              class="menu-option",
              c.label,
            )
          }),
        ),
      ])
    },
  )
}

///|
/// RUI captures the options at mount. Remount only for visible changes and
/// resolve each click against the live values, even if their labels are unchanged.
pub fn[T : Eq] component(
  input : @rabbita.Val[Input[T]?],
  id~ : String,
  class? : String,
  select : @cmd.Emit[T],
) -> @rabbita.Val[@html.Html] {
  let (_, choose) = @rabbita.create_state_with_input(
    input~,
    init=(_, _) => ((), @cmd.none),
    update=(_, input, key, _) => {
      guard input is Some(input) &&
        input.choices.iter().find_first(c => c.available && c.key == key)
        is Some(choice) else {
        return ((), @cmd.none)
      }
      ((), select(choice.value))
    },
  )
  input.switch_by(
    input => {
      guard input is Some(input) else {
        return @rabbita.Val::constant(@html.nothing)
      }
      input.render(id~, class?, choose)
    },
    by=input => {
      guard input is Some(input) else { return "" }
      let choices = input.choices.map(c => {
        let option : Json = [
          c.key,
          c.label,
          c.available,
          c.value == input.selected,
        ]
        option
      })
      let key : Json = [input.label, Json::array(choices)]
      key.stringify()
    },
  )
}
