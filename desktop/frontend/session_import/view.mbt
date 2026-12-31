///|
fn title(locale : @i18n.Locale) -> String {
  match locale {
    SimplifiedChinese => "导入对话"
    TraditionalChinese => "匯入對話"
    Japanese => "会話をインポート"
    Spanish => "Importar conversación"
    English => "Import conversation"
  }
}

///|
fn label(
  locale : @i18n.Locale,
  en~ : String,
  es~ : String,
  zh~ : String,
  tw~ : String,
  ja~ : String,
) -> String {
  match locale {
    English => en
    Spanish => es
    SimplifiedChinese => zh
    TraditionalChinese => tw
    Japanese => ja
  }
}

///|
const FileLimit = 16777216

///|
fn Content::description(
  content : Content,
  locale : @i18n.Locale,
) -> (String, String?) {
  match content.target {
    Host(target) =>
      (
        label(
          locale,
          en="Continue this chat in the selected project. Workspace files are not imported.",
          es="Continúa este chat en el proyecto seleccionado. No se importan archivos del espacio de trabajo.",
          zh="导入到所选项目并继续对话（不含原工作区文件）。",
          tw="匯入至所選專案並繼續對話（不含原工作區檔案）。",
          ja="選択したプロジェクトに会話をインポートします（ワークスペースファイルは除く）。",
        ),
        Some(target.workspace),
      )
    Cloud(..) =>
      (
        label(
          locale,
          en="Import an exported Cloud chat. Workspace files are not imported.",
          es="Importa un chat de Cloud exportado. No se importan archivos del espacio de trabajo.",
          zh="将导出的对话导入为新 Cloud 对话（不含原工作区文件）。",
          tw="將匯出的對話匯入為新 Cloud 對話（不含原工作區檔案）。",
          ja="エクスポートした Cloud 会話を新規チャットとしてインポートします（ワークスペースファイルは除く）。",
        ),
        None,
      )
  }
}

///|
fn file_label(locale : @i18n.Locale) -> String {
  label(
    locale,
    en="Import JSON file",
    es="Importar archivo JSON",
    zh="导入 JSON 文件",
    tw="匯入 JSON 檔案",
    ja="JSON ファイルをインポート",
  )
}

///|
fn link_label(locale : @i18n.Locale) -> String {
  label(
    locale,
    en="OpenSeek share link",
    es="Enlace compartido de OpenSeek",
    zh="OpenSeek 分享链接",
    tw="OpenSeek 分享連結",
    ja="OpenSeek 共有リンク",
  )
}

///|
fn import_label(locale : @i18n.Locale) -> String {
  label(
    locale,
    en="Import link",
    es="Importar enlace",
    zh="导入链接",
    tw="匯入連結",
    ja="リンクをインポート",
  )
}

///|
fn Content::status(content : Content, locale : @i18n.Locale) -> String {
  match content.operation {
    Ready => ""
    Reading =>
      label(
        locale,
        en="Choose a JSON file…",
        es="Elige un archivo JSON…",
        zh="请选择 JSON 文件…",
        tw="請選擇 JSON 檔案…",
        ja="JSON ファイルを選択…",
      )
    Importing =>
      label(
        locale,
        en="Importing…",
        es="Importando…",
        zh="正在导入…",
        tw="正在匯入…",
        ja="インポート中…",
      )
    Failed(failure) => failure.text(locale)
  }
}

///|
fn close_label(locale : @i18n.Locale) -> String {
  label(
    locale,
    en="Close",
    es="Cerrar",
    zh="关闭",
    tw="關閉",
    ja="閉じる",
  )
}

///|
pub fn Model::native_form(
  self : Model,
  locale : @i18n.Locale,
  allow_share~ : Bool = true,
) -> @mobile_shell.Form[Msg] {
  let form : @mobile_shell.Form[Msg] = @mobile_shell.Form::new()
  guard self.content is Some(content) else { return form }
  let (description, destination) = content.description(locale)
  form.navigation(title(locale), close_label(locale), Close)
  form.text(description, detail=destination.unwrap_or(""))
  let enabled = !content.operation.busy()
  if enabled {
    form.register_edit("file", text => ImportFile(text))
  }
  form.items.push({
    "kind": "file",
    "id": "file",
    "title": file_label(locale),
    "enabled": enabled,
    "maxBytes": FileLimit,
    "tooLarge": Failure::FileTooLarge.text(locale),
  })
  if allow_share {
    form.field(
      "link",
      link_label(locale),
      content.link,
      value => LinkChanged(value),
      enabled~,
    )
    form.button(
      "import",
      import_label(locale),
      ImportLink,
      enabled=enabled && !content.link.is_blank(),
    )
  }
  let status = content.status(locale)
  if !status.is_empty() {
    form.text(status, error=content.operation is Failed(_))
  }
  form
}

///|
fn dialog_contents(
  modal~ : @modal.Modal,
  locale~ : @i18n.Locale,
  model : Model,
  emit : @cmd.Emit[Msg],
  allow_share~ : Bool,
) -> @html.Html {
  guard model.content is Some(content) else { return @html.nothing }
  let busy = content.operation.busy()
  let (description, destination) = content.description(locale)
  let actions : Array[@html.Html] = [
    @rui.button(
      variant=Outline,
      disabled=busy,
      on_click=emit(PickFile),
      file_label(locale),
    ),
  ]
  if allow_share {
    actions.push(
      @rui.input(
        value=content.link,
        placeholder=link_label(locale),
        on_input=emit.map(value => LinkChanged(value)),
        attrs=@html.Attrs::build()
          .aria_label(link_label(locale))
          .data_set("focus-owner", "true"),
      ),
    )
    actions.push(
      @rui.button(
        disabled=busy || content.link.is_blank(),
        on_click=emit(ImportLink),
        import_label(locale),
      ),
    )
  }
  @html.fragment([
    @modal.header([
      @modal.title(modal~, title(locale)),
      @modal.close_button(
        modal~,
        aria_label=close_label(locale),
        title=close_label(locale),
        @icons.icon(@icons.icon_close),
      ),
    ]),
    @html.div([
      @modal.description(modal~, description),
      destination.map_or(@html.nothing, path => {
        @html.p(class="session-import-destination", path)
      }),
      @html.div(class="session-import-actions", actions),
      @html.div(
        class="session-import-status",
        attrs=@html.Attrs::build().role("status"),
        content.status(locale),
      ),
    ]),
  ])
}

///|
/// Controlled top-layer conversation import modal mounted via `ui/modal` only
/// while `state` is open and the mobile shell does not own `Transfers`.
pub fn component(
  locale~ : @rabbita.Val[@i18n.Locale],
  emit~ : @cmd.Emit[Msg],
  state~ : @rabbita.Val[Model],
  allow_share~ : @rabbita.Val[Bool] = @rabbita.Val::constant(true),
  on_open_sub? : (@cmd.Cmd) -> @sub.Sub,
) -> @rabbita.Val[@html.Html] {
  let target : @rabbita.Val[Model?] = state.map(model => {
    if @mobile_shell.owns(Transfers) || !model.is_open() {
      None
    } else {
      Some(model)
    }
  })
  @modal.view(
    id=DialogId,
    target~,
    on_close=emit(Close),
    aria_describedby="\{DialogId}-description",
    before_open=@mobile_shell.prepare_transfer_dialog,
    on_open_sub=close => {
      let transfer_sub = @mobile_shell.hosted_transfer_subscription(
        "\{DialogId}-hosted-transfer",
      )
      match on_open_sub {
        Some(extra) => @sub.batch([transfer_sub, extra(close)])
        None => transfer_sub
      }
    },
    class="dialog-size-medium dialog-surface",
    children=(modal, model_val) => {
      model_val.view3(locale, allow_share, (model, locale, allow_share) => {
        dialog_contents(modal~, locale~, model, emit, allow_share~)
      })
    },
  )
}
