///|
/// One selectable option in a settings select backed by `@rui.select`.
#derive(Eq)
pub(all) struct SettingOption {
  value : String
  label : String
}

///|
/// Render a full-width settings select backed by `@rui.select`.
///
/// `@rui.select` captures its options, initial selection, and disabled state at
/// mount time. Callers whose selection, disabled state, or localized labels can
/// change while mounted should wrap this in `Val::switch_by` keyed on those
/// changing fields.
pub fn setting(
  id~ : String,
  options~ : Array[SettingOption],
  selected~ : String,
  aria_label~ : String,
  change~ : @cmd.Emit[String],
  disabled~ : Bool = false,
  class? : String,
) -> @rabbita.Val[@html.Html] {
  let root_class = match class {
    Some(extra) if !extra.is_empty() => "setting-select \{extra}"
    _ => "setting-select"
  }
  let rui_options = options.map(option => {
    @rui.select_option(value=option.value, label=option.label)
  })
  let placeholder = options
    .iter()
    .find_first(option => option.value == selected)
    .map_or(aria_label, option => option.label)
  @rui.select(
    id~,
    class=root_class,
    options=rui_options,
    default_value=selected,
    placeholder~,
    disabled~,
    on_value_change=change,
    render=scope => {
      @html.fragment([
        @rui.select_trigger(
          scope~,
          id~,
          aria_label~,
          title=aria_label,
          class="setting-select-button field-surface",
          attrs=@html.Attrs::build().data_set("focus-owner", ""),
        ),
        @rui.select_content(
          scope~,
          class="menu-surface",
          attrs=@html.Attrs::build().aria_label(aria_label),
          options.map(option => {
            @rui.select_item(
              scope~,
              value=option.value,
              title=option.label,
              class="menu-option",
              option.label,
            )
          }),
        ),
      ])
    },
  )
}
