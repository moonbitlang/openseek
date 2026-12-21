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

  // 1. Transcript artifact cards (canonical `artifact/<name>` and legacy `scratch/artifact/`) hide Preview and call open_file.
  for
    artifact_path in [
      "artifact/demo.html", "./artifact/./demo.html", "artifact\\demo.html", "scratch/artifact/demo.html",
      "./scratch/artifact/./demo.html", "scratch\\artifact\\demo.html",
    ] {
    let menu = context_definition(
      cloud_input,
      FileLink(
        artifact_path,
        workspace_file=Some(artifact_path),
        workspace_dir=None,
      ),
      actions,
    ).unwrap()
    let items = labels(menu)
    assert_true(items.contains(ui(English, OpenLabel)))
    assert_false(items.contains(ui(English, PreviewFile)))
    assert_true(items.contains(ui(English, ShareFile)))
    assert_true(items.contains(ui(English, DownloadToLocal)))
    assert_eq(menu.text, artifact_path)
  }
  assert_eq(opened_files.length(), 6)
  assert_eq(opened_workspace.length(), 0)
  assert_eq(previewed.length(), 0)

  // 2. File-tree rows under workspace/scratch/artifact/ carry openseek-cloud:// URIs:
  //    Preview stays visible, Open dispatches open_workspace_file, and Copy Path keeps display path.
  let workspace_uri = "openseek-cloud://hash/scratch/artifact/demo.html"
  let tree_menu = context_definition(
    cloud_input,
    FileLink(
      "scratch/artifact/demo.html",
      workspace_file=Some(workspace_uri),
      workspace_dir=None,
    ),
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

  // 3. Ordinary workspace HTML cards (including nested `artifact/sub/demo.html`) keep Preview and use open_file.
  for ws_path in ["reports/demo.html", "artifact/sub/demo.html"] {
    let ws_card = context_definition(
      cloud_input,
      FileLink(ws_path, workspace_file=Some(ws_path), workspace_dir=None),
      actions,
    ).unwrap()
    let ws_items = labels(ws_card)
    assert_true(ws_items.contains(ui(English, PreviewFile)))
  }
  assert_eq(opened_files.length(), 8)
  assert_eq(previewed, [
    workspace_uri, "reports/demo.html", "artifact/sub/demo.html",
  ])

  // 4. Cloud file-tree directory rows under `artifact/<dir>` carry `workspace_dir`
  //    (and no `workspace_file`): omit Open (no misrouting to session artifacts) and
  //    render Copy Path cleanly without a leading Separator.
  let cloud_dir_uri = "openseek-cloud://hash/artifact/sub"
  let cloud_dir_menu = context_definition(
    cloud_input,
    FileLink(
      "artifact/sub",
      workspace_file=None,
      workspace_dir=Some(cloud_dir_uri),
    ),
    actions,
  ).unwrap()
  assert_eq(labels(cloud_dir_menu), [])
  assert_eq(cloud_dir_menu.text, "artifact/sub")
  let web_def = cloud_dir_menu.web(English)
  assert_eq(web_def.entries.length(), 1)
  assert_true(web_def.entries[0] is Action(_))
  assert_eq(opened_files.length(), 8)
  assert_eq(opened_workspace, [workspace_uri])
}

///|
test "Local context menu routes openseek:// file-tree rows via open_workspace_file and URI reveal" {
  let opened_files : Array[String] = []
  let opened_workspace : Array[String] = []
  let revealed : Array[String] = []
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
    reveal_file: path => {
      revealed.push(path)
      @cmd.none
    },
    share_file: _ => @cmd.none,
    preview_file: _ => @cmd.none,
    download_file: _ => @cmd.none,
  }
  let local_input : ContextInput = {
    platform: MacOS,
    scope: "local:session-1",
    open_web_links_in_app: true,
    reveal_files: true,
    preview_files: true,
    share_files: true,
    download_files: false,
    downloading: false,
  }
  let tree_uri = "openseek://local/work/artifact/demo.html"
  let tree_menu = context_definition(
    local_input,
    FileLink(
      "artifact/demo.html",
      workspace_file=Some(tree_uri),
      workspace_dir=None,
    ),
    actions,
  ).unwrap()
  assert_eq(tree_menu.text, "artifact/demo.html")
  assert_eq(opened_workspace, [tree_uri])
  assert_eq(opened_files, [])
  assert_eq(revealed, [tree_uri])
  // File-tree directory row `artifact/sub` carries openseek:// workspace_dir (no file-only actions)
  // and routes both Open and Reveal through its workspace URI rather than session artifacts.
  let dir_uri = "openseek://local/work/artifact/sub"
  let dir_menu = context_definition(
    local_input,
    FileLink("artifact/sub", workspace_file=None, workspace_dir=Some(dir_uri)),
    actions,
  ).unwrap()
  assert_eq(dir_menu.text, "artifact/sub")
  assert_eq(opened_workspace, [tree_uri, dir_uri])
  assert_eq(opened_files, [])
  assert_eq(revealed, [tree_uri, dir_uri])
  // Transcript card carries relative path (no openseek:// scheme) -> open_file + relative reveal.
  let card_menu = context_definition(
    local_input,
    FileLink(
      "artifact/demo.html",
      workspace_file=Some("artifact/demo.html"),
      workspace_dir=None,
    ),
    actions,
  ).unwrap()
  assert_eq(card_menu.text, "artifact/demo.html")
  assert_eq(opened_files, ["artifact/demo.html"])
  assert_eq(opened_workspace, [tree_uri, dir_uri])
  assert_eq(revealed, [tree_uri, dir_uri, "artifact/demo.html"])
}
