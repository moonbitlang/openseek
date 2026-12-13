///|
test "Apple desktop shortcuts use macOS symbols and include Cmd+J and Cmd+W" {
  let groups = @keyboard_shortcuts.sections(
    locale=@i18n.English,
    is_apple=true,
    is_desktop=true,
  )
  assert_eq(groups.map(group => group.id), ["general", "navigation", "composer"])
  assert_eq(groups[0].entries[0].chords, [["⌘", "N"]])
  assert_eq(groups[0].entries[2].chords, [["⌘", "."]])
  assert_eq(groups[0].entries[3].chords, [["⌘", "/"]])
  assert_eq(groups[1].entries[2].chords, [["⌘", "⇧", "F"]])
  assert_eq(groups[1].entries[5].chords, [["⌘", "J"], ["⌃", "`"]])
  assert_eq(groups[1].entries.length(), 7)
  assert_eq(groups[1].entries[6].chords, [["⌘", "W"]])
  assert_eq(groups[2].entries[4].chords, [["@"], ["#"]])
  assert_eq(@keyboard_shortcuts.trigger_keys(is_apple=true), ["⌘", "/"])
}

///|
test "Windows/Linux shortcuts use Ctrl/Shift labels and omit macOS-only chords" {
  let groups = @keyboard_shortcuts.sections(
    locale=@i18n.English,
    is_apple=false,
    is_desktop=true,
  )
  assert_eq(groups[0].entries[0].chords, [["Ctrl", "N"]])
  assert_eq(groups[1].entries[2].chords, [["Ctrl", "Shift", "F"]])
  assert_eq(groups[1].entries[5].chords, [["Ctrl", "`"]])
  assert_eq(groups[1].entries.length(), 6)
  assert_eq(groups[2].entries[1].chords, [["Shift", "Enter"]])
  assert_eq(@keyboard_shortcuts.trigger_keys(is_apple=false), ["Ctrl", "/"])
}

///|
test "Apple browser shell omits desktop-only Cmd+W close chord" {
  let groups = @keyboard_shortcuts.sections(
    locale=@i18n.SimplifiedChinese,
    is_apple=true,
    is_desktop=false,
  )
  assert_eq(groups[0].title, "通用")
  assert_eq(groups[1].title, "导航与面板")
  assert_eq(groups[2].title, "输入与对话")
  assert_eq(groups[1].entries.length(), 6)
}
