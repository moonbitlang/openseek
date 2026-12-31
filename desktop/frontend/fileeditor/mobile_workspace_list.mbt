///|
fn mobile_search_candidate_files(state : State) -> Array[@pathx.Relative] {
  match state.index {
    IndexReady(files~, ..) => files
    _ => {
      let seen : Map[String, Bool] = Map([])
      let collected : Array[@pathx.Relative] = []
      for _, entries in state.children {
        for entry in entries {
          if !entry.is_dir && !seen.contains(entry.path.0) {
            seen[entry.path.0] = true
            collected.push(entry.path)
          }
        }
      }
      collected
    }
  }
}

///|
fn mobile_file_split(path : String) -> (String, String) {
  match [..path.split("/")] {
    [] => (path, "")
    [last] => (last.to_owned(), "")
    [.. parents, last] =>
      (last.to_owned(), parents.map(p => p.to_owned()).join("/"))
  }
}

///|
fn mobile_list_text(
  locale : @i18n.Locale,
  en : String,
  zh_hans : String,
  zh_hant : String,
  ja : String,
  es : String,
) -> String {
  match locale {
    English => en
    SimplifiedChinese => zh_hans
    TraditionalChinese => zh_hant
    Japanese => ja
    Spanish => es
  }
}

///|
fn mobile_file_icon_name(name : String) -> String {
  let lower = name.to_lower()
  if lower.has_suffix(".pdf") {
    "pdf"
  } else if lower.has_suffix(".pptx") ||
    lower.has_suffix(".ppt") ||
    lower.has_suffix(".key") {
    "slides"
  } else if lower.has_suffix(".xlsx") ||
    lower.has_suffix(".xls") ||
    lower.has_suffix(".csv") ||
    lower.has_suffix(".tsv") {
    "sheet"
  } else if lower.has_suffix(".docx") || lower.has_suffix(".doc") {
    "word"
  } else if lower.has_suffix(".png") ||
    lower.has_suffix(".jpg") ||
    lower.has_suffix(".jpeg") ||
    lower.has_suffix(".gif") ||
    lower.has_suffix(".webp") ||
    lower.has_suffix(".svg") ||
    lower.has_suffix(".heic") ||
    lower.has_suffix(".ico") {
    "image"
  } else if lower.has_suffix(".md") ||
    lower.has_suffix(".mdx") ||
    lower.has_suffix(".markdown") ||
    lower.has_suffix(".txt") {
    "markdown"
  } else if lower.has_suffix(".mbt") ||
    lower.has_suffix(".mbti") ||
    lower.has_suffix(".mbtx") ||
    lower.has_suffix(".typ") ||
    lower.has_suffix(".ts") ||
    lower.has_suffix(".tsx") ||
    lower.has_suffix(".js") ||
    lower.has_suffix(".mjs") ||
    lower.has_suffix(".jsx") ||
    lower.has_suffix(".kt") ||
    lower.has_suffix(".swift") ||
    lower.has_suffix(".py") ||
    lower.has_suffix(".rs") ||
    lower.has_suffix(".go") ||
    lower.has_suffix(".c") ||
    lower.has_suffix(".h") ||
    lower.has_suffix(".cpp") ||
    lower.has_suffix(".java") ||
    lower.has_suffix(".json") ||
    lower.has_suffix(".toml") ||
    lower.has_suffix(".yaml") ||
    lower.has_suffix(".yml") ||
    lower.has_suffix(".css") ||
    lower.has_suffix(".html") ||
    lower.has_suffix(".sh") ||
    lower == "moon.mod" ||
    lower == "moon.pkg" ||
    lower == "justfile" ||
    lower == "makefile" {
    "code"
  } else {
    "file"
  }
}

///|
fn mobile_change_badge(kind : ChangeKind) -> (String, String) {
  match kind {
    ChangeAdded => ("A", "added")
    ChangeUntracked => ("U", "added")
    ChangeDeleted => ("D", "deleted")
    ChangeRenamed => ("R", "modified")
    ChangeCopied => ("C", "modified")
    ChangeUnmerged => ("!", "deleted")
    ChangeTypeChanged => ("T", "modified")
    ChangeSubmodule => ("S", "neutral")
    ChangeSymlink => ("L", "neutral")
    ChangeModified | ChangeUnknown => ("M", "modified")
  }
}

///|
fn mobile_list_row_json(
  id : String,
  title : String,
  detail? : String,
  mono_detail~ : Bool = false,
  icon~ : String,
  indent~ : Int32 = 0,
  badge? : String,
  badge_tone? : String,
  disclosure~ : String = "chevron",
  loading~ : Bool = false,
  enabled~ : Bool = true,
) -> Json {
  {
    "id": Json::string(id),
    "title": Json::string(title),
    "detail": match detail {
      Some(value) if !value.is_empty() => Json::string(value)
      _ => Json::null()
    },
    "monoDetail": Json::boolean(mono_detail),
    "icon": Json::string(icon),
    "indent": Json::number(indent.to_double()),
    "badge": match badge {
      Some(value) if !value.is_empty() => Json::string(value)
      _ => Json::null()
    },
    "badgeTone": match badge_tone {
      Some(value) if !value.is_empty() => Json::string(value)
      _ => Json::null()
    },
    "disclosure": Json::string(disclosure),
    "loading": Json::boolean(loading),
    "enabled": Json::boolean(enabled),
  }
}

///|
fn mobile_list_payload(
  loading~ : Bool = false,
  empty? : String,
  error? : String,
  groups~ : Array[Json] = [],
) -> Json {
  {
    "loading": Json::boolean(loading),
    "empty": match empty {
      Some(value) if !value.is_empty() => Json::string(value)
      _ => Json::null()
    },
    "error": match error {
      Some(value) if !value.is_empty() => Json::string(value)
      _ => Json::null()
    },
    "groups": Json::array(groups),
  }
}

///|
fn mobile_list_group_json(title? : String, rows : Array[Json]) -> Json {
  {
    "title": match title {
      Some(value) if !value.is_empty() => Json::string(value)
      _ => Json::null()
    },
    "rows": Json::array(rows),
  }
}

///|
fn collect_mobile_file_rows(
  state : State,
  locale : @i18n.Locale,
  dir : @pathx.Relative,
  depth : Int32,
  next_id : () -> String,
  register : (String, String, Msg, Bool) -> Unit,
  rows : Array[Json],
) -> Unit {
  guard state.children.get(dir) is Some(entries) else { return }
  for entry in entries {
    let id = next_id()
    let clamped_indent = if depth > 6 { 6 } else { depth }
    if entry.is_dir {
      let is_open = state.expanded.contains(entry.path)
      let is_loading = state.loading.contains(entry.path)
      register(id, entry.name, DirToggle(entry.path), true)
      rows.push(
        mobile_list_row_json(
          id,
          entry.name,
          icon=if is_open { "folderOpen" } else { "folder" },
          indent=clamped_indent,
          disclosure=if is_open { "expanded" } else { "collapsed" },
          loading=is_loading,
        ),
      )
      if is_open {
        if state.directory_errors.get(entry.path) is Some(failure) {
          let retry_id = next_id()
          let retry_label = mobile_list_text(
            locale, "Retry", "重试", "重試", "再試行", "Reintentar",
          )
          register(retry_id, retry_label, DirExpand(entry.path), true)
          rows.push(
            mobile_list_row_json(
              retry_id,
              retry_label,
              detail=failure.text(locale),
              icon="refresh",
              indent=if depth + 1 > 6 { 6 } else { depth + 1 },
              disclosure="none",
            ),
          )
        } else {
          collect_mobile_file_rows(
            state,
            locale,
            entry.path,
            depth + 1,
            next_id,
            register,
            rows,
          )
        }
      }
    } else {
      register(
        id,
        entry.name,
        FileSelected(path=entry.path, name=entry.name),
        true,
      )
      rows.push(
        mobile_list_row_json(
          id,
          entry.name,
          icon=mobile_file_icon_name(entry.name),
          indent=clamped_indent,
          disclosure="chevron",
        ),
      )
    }
  }
}

///|
pub fn State::mobile_workspace_list(
  self : State,
  ctx : Ctx,
  locale~ : @i18n.Locale = English,
  register : (String, String, Msg, Bool) -> Unit,
) -> Json {
  if !ctx.checkout_ready() && ctx.placement is None {
    return mobile_list_payload(loading=true)
  }
  if ctx.placement is Some(@interop.MissingWorktree(..)) {
    return mobile_list_payload(empty=ui(locale, MissingCheckout))
  }
  if ctx.owner.session().is_empty() || ctx.root() is None {
    return mobile_list_payload(empty=ui(locale, NoConversation))
  }

  let mut seq = 0
  let next_id = () => {
    let id = "ws:\{seq}"
    seq += 1
    id
  }

  match self.explorer_mode {
    ExplorerFiles => {
      let root = @pathx.Relative("")
      if !self.children.contains(root) {
        if self.directory_errors.get(root) is Some(failure) {
          let retry_id = next_id()
          let retry_label = mobile_list_text(
            locale, "Retry", "重试", "重試", "再試行", "Reintentar",
          )
          register(retry_id, retry_label, DirExpand(root), true)
          let retry_row = mobile_list_row_json(
            retry_id,
            retry_label,
            icon="refresh",
            disclosure="none",
          )
          return mobile_list_payload(error=failure.text(locale), groups=[
            mobile_list_group_json([retry_row]),
          ])
        }
        return mobile_list_payload(loading=true)
      }
      let rows : Array[Json] = []
      collect_mobile_file_rows(self, locale, root, 0, next_id, register, rows)
      if rows.is_empty() {
        mobile_list_payload(
          empty=mobile_list_text(
            locale, "No files in this workspace.", "此工作区暂无文件", "此工作區暫無檔案",
            "このワークスペースにファイルはありません", "No hay archivos en este espacio de trabajo.",
          ),
        )
      } else {
        mobile_list_payload(error?=self.error.map(err => err.text(locale)), groups=[
          mobile_list_group_json(rows),
        ])
      }
    }
    ExplorerChanges =>
      match self.changes {
        ChangeListIdle | ChangeListLoading(..) =>
          mobile_list_payload(loading=true)
        ChangeListFailed(message) => mobile_list_payload(error=message)
        ChangeListReady(repository=false, ..) =>
          mobile_list_payload(
            empty=mobile_list_text(
              locale, "Not a Git repository.", "当前工作区不是 Git 仓库",
              "目前工作區不是 Git 儲存庫", "Git リポジトリではありません",
              "No es un repositorio Git.",
            ),
          )
        ChangeListReady(repository=true, files~, ..) =>
          if files.is_empty() {
            mobile_list_payload(
              empty=mobile_list_text(
                locale, "No uncommitted changes.", "没有未提交的更改", "沒有未提交的變更",
                "未コミットの変更はありません", "No hay cambios sin confirmar.",
              ),
            )
          } else {
            let rows : Array[Json] = []
            for change in files {
              let id = next_id()
              let (name, parent) = mobile_file_split(change.path.0)
              let detail = match change.original_path {
                Some(orig) =>
                  if parent.is_empty() {
                    orig.0
                  } else {
                    "\{orig.0} → \{parent}"
                  }
                None => parent
              }
              let (badge, badge_tone) = mobile_change_badge(change.kind)
              let enabled = !(change.kind is (ChangeSubmodule | ChangeSymlink)) &&
                !change.path.0.has_suffix("/")
              register(id, name, ChangedFileSelected(change), enabled)
              rows.push(
                mobile_list_row_json(
                  id,
                  name,
                  detail~,
                  mono_detail=true,
                  icon=mobile_file_icon_name(name),
                  badge~,
                  badge_tone~,
                  disclosure=if enabled { "chevron" } else { "none" },
                  enabled~,
                ),
              )
            }
            mobile_list_payload(groups=[mobile_list_group_json(rows)])
          }
      }
    ExplorerSearch => {
      let snap = self.search.mobile_snapshot(locale~)
      let needle = snap.query.trim().to_owned().to_lower()
      if needle.is_empty() {
        return mobile_list_payload(
          empty=mobile_list_text(
            locale, "Search file names or code in this workspace.", "输入关键词搜索工作区文件名或代码",
            "輸入關鍵字搜尋工作區檔案名稱或程式碼", "ファイル名またはコードを検索",
            "Busca nombres de archivo o código en este espacio de trabajo.",
          ),
        )
      }
      let groups : Array[Json] = []
      let prefix_hits : Array[(@pathx.Relative, String, String)] = []
      let other_hits : Array[(@pathx.Relative, String, String)] = []
      for rel in mobile_search_candidate_files(self) {
        if rel.0.to_lower().contains(needle) {
          let (name, parent) = mobile_file_split(rel.0)
          if name.to_lower().has_prefix(needle) {
            prefix_hits.push((rel, name, parent))
          } else {
            other_hits.push((rel, name, parent))
          }
        }
      }
      let file_rows : Array[Json] = []
      for group_hits in [prefix_hits, other_hits] {
        for item in group_hits {
          if file_rows.length() >= 30 {
            break
          }
          let (rel, name, parent) = item
          let id = next_id()
          register(id, name, FileSelected(path=rel, name~), true)
          file_rows.push(
            mobile_list_row_json(
              id,
              name,
              detail=parent,
              mono_detail=true,
              icon=mobile_file_icon_name(name),
              disclosure="chevron",
            ),
          )
        }
      }
      if !file_rows.is_empty() {
        groups.push(
          mobile_list_group_json(title=ui(locale, FilesLabel), file_rows),
        )
      }

      let code_rows : Array[Json] = []
      for hit in snap.hits {
        let (name, parent) = mobile_file_split(hit.path)
        let id = next_id()
        register(
          id,
          name,
          SearchMatchSelected(path=hit.path, range=hit.range),
          true,
        )
        let title = if parent.is_empty() { name } else { "\{parent}/\{name}" }
        code_rows.push(
          mobile_list_row_json(
            id,
            title,
            detail=hit.snippet,
            mono_detail=true,
            icon=mobile_file_icon_name(name),
            badge="L\{hit.line}",
            badge_tone="neutral",
            disclosure="chevron",
          ),
        )
      }
      if !code_rows.is_empty() {
        let heading = mobile_list_text(
          locale,
          "Code matches (\{snap.match_count})",
          "代码匹配（\{snap.match_count} 处）",
          "程式碼符合（\{snap.match_count} 處）",
          "コード一致（\{snap.match_count} 件）",
          "Coincidencias de código (\{snap.match_count})",
        )
        groups.push(mobile_list_group_json(title=heading, code_rows))
      }

      if !groups.is_empty() {
        mobile_list_payload(loading=snap.loading, error?=snap.error, groups~)
      } else if snap.loading {
        mobile_list_payload(loading=true)
      } else if snap.error is Some(err) {
        mobile_list_payload(error=err)
      } else {
        mobile_list_payload(
          empty=mobile_list_text(
            locale, "No matching files or code found.", "未找到匹配的文件或代码",
            "找不到符合的檔案或程式碼", "一致するファイルまたはコードが見つかりません",
            "No se encontraron archivos ni código coincidentes.",
          ),
        )
      }
    }
  }
}
