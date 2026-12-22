///|
/// Only the display key is rendered. The value can include account access.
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
fn[T : Eq] Input::selected_key(self : Input[T]) -> String {
  self.choices
  .iter()
  .find_first(c => c.value == self.selected)
  .map_or("", c => c.key)
}

///|
pub fn[T : Eq, M] Input::picker(
  self : Input[T],
  form : @mobile_shell.Form[M],
  id : String,
  choose : (T) -> M,
) -> Unit {
  let options = self.choices.filter(c => c.available || c.value == self.selected)
  form.picker(
    id,
    self.label,
    self.selected_key(),
    options.map(c => (c.key, c.label)),
    key => choose(options.iter().find_first(c => c.key == key).unwrap().value),
    enabled=options.length() > 1,
  )
}

///|
pub fn local_label(locale : @i18n.Locale) -> String {
  match locale {
    English => "This computer"
    Spanish => "Este equipo"
    SimplifiedChinese => "此电脑"
    TraditionalChinese => "此電腦"
    Japanese => "このコンピュータ"
  }
}

///|
pub fn cloud_label(locale : @i18n.Locale) -> String {
  match locale {
    English => "Cloud"
    Spanish => "Nube"
    SimplifiedChinese => "云端"
    TraditionalChinese => "雲端"
    Japanese => "クラウド"
  }
}

///|
pub fn device_label(
  locale : @i18n.Locale,
  label : String,
  available : Bool,
) -> String {
  if available {
    return label
  }
  match locale {
    English => "\{label} (Offline)"
    Spanish => "\{label} (Sin conexión)"
    SimplifiedChinese => "\{label}（离线）"
    TraditionalChinese => "\{label}（離線）"
    Japanese => "\{label}（オフライン）"
  }
}

///|
fn[T : Eq] Input::render(
  self : Input[T],
  id~ : String,
  class~ : String,
  choose : @cmd.Emit[String],
) -> @rabbita.Val[@html.Html] {
  @rui.select(
    id~,
    class="source-selector \{class}",
    options=self.choices.map(c => {
      @rui.select_option(value=c.key, label=c.label, disabled=!c.available)
    }),
    default_value=self.selected_key(),
    disabled=self.choices.all(c => !c.available),
    placeholder=self.label,
    on_value_change=choose,
    render=scope => {
      @html.fragment([
        @rui.select_trigger(
          scope~,
          aria_label=self.label,
          class="setting-select-button field-surface",
        ),
        @rui.select_content(
          scope~,
          class="menu-surface",
          self.choices.map(choice => {
            @rui.select_item(
              scope~,
              value=choice.key,
              disabled=!choice.available,
              class="menu-option",
              choice.label,
            )
          }),
        ),
      ])
    },
  )
}

///|
/// Resolve each click against the live account even when its label is unchanged.
pub fn[T : Eq] component(
  input : @rabbita.Val[Input[T]?],
  id~ : String,
  class~ : String,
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
      match input {
        Some(input) => input.render(id~, class~, choose)
        None => @rabbita.Val::constant(@html.nothing)
      }
    },
    by=input => {
      match input {
        None => ""
        Some(input) => {
          let choices = input.choices.map(c => {
            let option : Json = [c.key, c.label, c.available]
            option
          })
          let key : Json = [
            input.label,
            input.selected_key(),
            Json::array(choices),
          ]
          key.stringify()
        }
      }
    },
  )
}
