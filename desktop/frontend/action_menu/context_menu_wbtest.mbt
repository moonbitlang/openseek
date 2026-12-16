///|
test "Cloud context menu hides Preview on artifact cards and routes workspace tree Open separately" {
  let opened_files : Array[String] = []
  let opened_workspace : Array[String] = []
  let previewed : Array[String] = []
  let actions : ContextActions = {
    open_link: _ => @cmd.none,
    open_external_link: _ => @cmd.none,
    open_file: path => {
      opened_files.push(path)
      @cmd.none
    },
    open_workspace_file: uri => {
      opened_workspace.push(uri)
      @cmd.none
    },
    reveal_file: _ => @cmd.none,
    share_file: _ => @cmd.none,
    preview_file: path => {
      previewed.push(path)
      @cmd.none
    },
    download_file: _ => @cmd.none,
  }
  let cloud_input : ContextInput = {
    platform: Web,
    scope: "cloud:session-a",
    open_web_links_in_app: false,
    reveal_files: false,
    preview_files: true,
    share_files: true,
    download_files: true,
    downloading: false,
  }
  let labels = (menu : ContentMenu) => {
    menu.entries.filter_map(entry => {
      match entry {
        Action(item) => Some(item.label)
        Separator => None
      }
    })
  }

  // 1. Transcript artifact cards (including normalized ./ and \) hide Preview and call open_file.
  for
    artifact_path in [
      "scratch/artifact/demo.html", "./scratch/artifact/./demo.html", "scratch\\artifact\\demo.html",
    ] {
    let menu = context_definition(
      cloud_input,
      FileLink(artifact_path, workspace_file=Some(artifact_path)),
      actions,
    ).unwrap()
    let items = labels(menu)
    assert_true(items.contains(ui(English, OpenLabel)))
    assert_false(items.contains(ui(English, PreviewFile)))
    assert_true(items.contains(ui(English, ShareFile)))
    assert_true(items.contains(ui(English, DownloadToLocal)))
    assert_eq(menu.text, artifact_path)
  }
  assert_eq(opened_files.length(), 3)
  assert_eq(opened_workspace.length(), 0)
  assert_eq(previewed.length(), 0)

  // 2. File-tree rows under workspace/scratch/artifact/ carry openseek-cloud:// URIs:
  //    Preview stays visible, Open dispatches open_workspace_file, and Copy Path keeps display path.
  let workspace_uri = "openseek-cloud://hash/scratch/artifact/demo.html"
  let tree_menu = context_definition(
    cloud_input,
    FileLink("scratch/artifact/demo.html", workspace_file=Some(workspace_uri)),
    actions,
  ).unwrap()
  let tree_items = labels(tree_menu)
  assert_true(tree_items.contains(ui(English, OpenLabel)))
  assert_true(tree_items.contains(ui(English, PreviewFile)))
  assert_true(tree_items.contains(ui(English, ShareFile)))
  assert_true(tree_items.contains(ui(English, DownloadToLocal)))
  assert_eq(tree_menu.text, "scratch/artifact/demo.html")
  assert_eq(opened_workspace, [workspace_uri])
  assert_eq(previewed, [workspace_uri])

  // 3. Ordinary workspace HTML cards keep Preview and use open_file.
  let ws_card = context_definition(
    cloud_input,
    FileLink("reports/demo.html", workspace_file=Some("reports/demo.html")),
    actions,
  ).unwrap()
  let ws_items = labels(ws_card)
  assert_true(ws_items.contains(ui(English, PreviewFile)))
  assert_eq(opened_files.length(), 4)
  assert_eq(previewed, [workspace_uri, "reports/demo.html"])
}
