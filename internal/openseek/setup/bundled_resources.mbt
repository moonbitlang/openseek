///|
fn excluded_resource_path(path : String) -> Bool {
  // The two human-oriented tutorials stay on disk, but the model looks facts up
  // in `language/` and `toolchain/` instead.
  for segment in path.split("/") {
    if segment.has_prefix("gmachine") || segment == "for-go-programmers" {
      return true
    }
  }
  false
}

///|
fn resource_layout(directories : Array[String]) -> String {
  let children : Map[String, Array[String]] = Map([])
  for path in directories {
    if excluded_resource_path(path) {
      continue
    }
    let (parent, name) = match path.rev_find("/") {
      Some(index) => (path[:index].to_owned(), path[index + 1:].to_owned())
      None => ("", path)
    }
    match children.get(parent) {
      Some(list) => list.push(name)
      None => children[parent] = [name]
    }
  }
  let tree = StringBuilder()
  tree.write_string(".")
  fn visit(parent : String, prefix : String) -> Unit {
    guard children.get(parent) is Some(names) else { return }
    for index, name in names {
      let last = index == names.length() - 1
      let branch = if last { "└── " } else { "├── " }
      tree.write_string("\n\{prefix}\{branch}\{name}")
      let next_prefix = prefix + (if last { "    " } else { "│   " })
      let child = if parent.is_empty() { name } else { "\{parent}/\{name}" }
      visit(child, next_prefix)
    }
  }
  visit("", "")
  tree.to_string()
}
