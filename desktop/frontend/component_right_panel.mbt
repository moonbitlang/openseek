///|
/// Project durable panel data into the independent right-panel package.
fn Model::right_panel_input(self : Model) -> @right_panel.Input {
  @right_panel.Input(
    dock=self.dock_state(),
    jobs=self.jobs,
    github=self.github,
    file_panel=self.file_panel,
    preview=self.preview,
    annotation=self.browser_chrome.annotation(),
    file_ctx=file_ctx(self),
    is_desktop=self.is_desktop,
    share_files=!self.is_domestic_web(),
    allow_github=!self.is_domestic_web(),
    visible=self.file_panel_visible(),
    menu_open=self.right_panel_menu_open,
    expanded=self.right_panel_expanded,
    reveal_label=match self.context_menu_input() {
      { reveal_files: true, platform: MacOS, .. } =>
        Some(
          match self.locale {
            SimplifiedChinese => "在访达中打开"
            TraditionalChinese => "在訪達中開啟"
            Japanese => "Finder で開く"
            English => "Open in Finder"
            Spanish => "Abrir en Finder"
          },
        )
      { reveal_files: true, platform: Windows, .. } =>
        Some(
          match self.locale {
            SimplifiedChinese => "在文件资源管理器中打开"
            TraditionalChinese => "在檔案總管中開啟"
            Japanese => "エクスプローラーで開く"
            English => "Open in File Explorer"
            Spanish => "Abrir en el Explorador de archivos"
          },
        )
      { reveal_files: true, platform: Linux, .. } =>
        Some(
          match self.locale {
            SimplifiedChinese => "在文件夹中打开"
            TraditionalChinese => "在資料夾中開啟"
            Japanese => "フォルダーで開く"
            English => "Open in Folder"
            Spanish => "Abrir en la carpeta"
          },
        )
      _ => None
    },
    workflows=if self.workflows_visible() {
      let items = match self.cloud_conversation() {
        Some(conv) => conv.items(self.locale)
        None => self.active_conversation().map_or([], conv => conv.messages)
      }
      [
        ..self.active_conversation().map_or([], conv => conv.workflows),
        ..@workflow.script_runs(
          self.dock_owner().session(),
          items,
          self.jobs.jobs,
        ),
      ]
    } else {
      []
    },
  )
}

///|
fn Model::workflows_visible(self : Model) -> Bool {
  self.dock_state().active is Some(Workflows) && self.file_panel_visible()
}
