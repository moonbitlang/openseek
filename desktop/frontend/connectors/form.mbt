///|
fn text(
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
priv enum Action {
  Refresh
  Connect(String)
  Disconnect(String)
  Cancel
  Authorize(String)
}

///|
fn Action::id(self : Action) -> String {
  match self {
    Refresh => "refresh"
    Connect(id) => "connect:" + id
    Disconnect(id) => "disconnect:" + id
    Cancel => "cancel"
    Authorize(_) => "authorize"
  }
}

///|
pub(all) enum FormIntent {
  Send(Msg)
  OpenAuthorization(String)
}

///|
fn Action::intent(self : Action) -> FormIntent {
  match self {
    Refresh => Send(Refresh)
    Connect(id) => Send(Connect(id))
    Disconnect(id) => Send(Disconnect(id))
    Cancel => Send(Cancel)
    Authorize(url) => OpenAuthorization(url)
  }
}

///|
priv struct Button {
  action : Action
  label : String
  enabled : Bool
}

///|
priv enum Status {
  Status(String)
  Success(String)
  Error(String)
  Code(String)
}

///|
priv struct Row {
  id : String
  title : String
  detail : String?
  statuses : Array[Status]
  controls : Array[Button]
  stack : Bool
}

///|
fn row(
  id : String,
  title : String,
  detail? : String,
  statuses~ : Array[Status] = [],
  controls~ : Array[Button] = [],
  stack~ : Bool = false,
) -> Row {
  { id, title, detail, statuses, controls, stack, }
}

///|
struct Form {
  heading : String
  refresh : Button
  rows : Array[Row]
}

///|
pub fn Form::resolve(self : Form, id : String) -> FormIntent? {
  if id == self.refresh.action.id() && self.refresh.enabled {
    return Some(self.refresh.action.intent())
  }
  for row in self.rows {
    for button in row.controls {
      if button.enabled && button.action.id() == id {
        return Some(button.action.intent())
      }
    }
  }
  None
}

///|
pub fn State::form(
  self : State,
  locale : @i18n.Locale,
  cloud~ : Bool = false,
  disconnected? : String,
) -> Form {
  let idle = self.operation is Idle
  let rows = []
  if self.error is Some(error) {
    rows.push(
      row(
        "error",
        text(
          locale,
          en="Authorization failed",
          es="Error de autorización",
          zh="授权失败",
          tw="授權失敗",
          ja="認証に失敗しました",
        ),
        statuses=[Error(error)],
        stack=true,
      ),
    )
  }
  if self.operation is Loading {
    rows.push(
      row(
        "loading",
        text(
          locale,
          en="Loading…",
          es="Cargando…",
          zh="加载中…",
          tw="載入中…",
          ja="読み込み中…",
        ),
      ),
    )
  }
  if self.is_empty() {
    rows.push(
      row(
        "empty",
        text(
          locale,
          en="No MCP servers found in installed skills.",
          es="No se encontraron servidores MCP en las habilidades instaladas.",
          zh="已安装的技能中没有 MCP 服务器。",
          tw="已安裝的技能中沒有 MCP 伺服器。",
          ja="インストール済みスキルに MCP サーバーが見つかりません。",
        ),
      ),
    )
  }
  for server in self.rows {
    let statuses = []
    let controls = []
    if server.error is Some(error) {
      statuses.push(Error(error))
    }
    if server.auth == "oauth" {
      if server.error is None {
        let authorized = server.connected && disconnected != Some(server.name)
        statuses.push(
          if authorized && cloud {
            Success(
              text(
                locale,
                en="Connected to Cloud",
                es="Conectado a Cloud",
                zh="已连接到 Cloud",
                tw="已連線至 Cloud",
                ja="Cloud に接続済み",
              ),
            )
          } else if authorized {
            Success(
              text(
                locale,
                en="Authorized on this computer",
                es="Autorizado en este equipo",
                zh="已在这台电脑上授权",
                tw="已在這台電腦上授權",
                ja="このコンピューターで認証済み",
              ),
            )
          } else {
            Status(
              text(
                locale,
                en="Not authorized",
                es="No autorizado",
                zh="未授权",
                tw="未授權",
                ja="未認証",
              ),
            )
          },
        )
      }
      let reconnect = server.connected || server.error is Some(_)
      controls.push({
        action: Connect(server.id),
        label: if reconnect {
          text(
            locale,
            en="Reconnect",
            es="Volver a conectar",
            zh="重新授权",
            tw="重新授權",
            ja="再認証",
          )
        } else {
          text(
            locale,
            en="Connect",
            es="Conectar",
            zh="连接",
            tw="連線",
            ja="接続",
          )
        },
        enabled: idle,
      })
      if reconnect {
        controls.push({
          action: Disconnect(server.id),
          label: text(
            locale,
            en="Disconnect",
            es="Desconectar",
            zh="断开授权",
            tw="中斷授權",
            ja="認証を解除",
          ),
          enabled: idle,
        })
      }
    } else if server.error is None {
      statuses.push(
        Status(
          if server.auth == "helper" {
            text(
              locale,
              en="Uses a credentials helper",
              es="Usa un asistente de credenciales",
              zh="使用凭据助手",
              tw="使用認證輔助程式",
              ja="資格情報ヘルパーを使用",
            )
          } else {
            text(
              locale,
              en="No sign-in required",
              es="No requiere inicio de sesión",
              zh="无需登录",
              tw="無需登入",
              ja="ログイン不要",
            )
          },
        ),
      )
    }
    rows.push(
      row(
        "server:" + server.id,
        server.name,
        detail=text(
            locale,
            en="Skill: ",
            es="Habilidad: ",
            zh="技能：",
            tw="技能：",
            ja="スキル：",
          ) +
          server.skill,
        statuses~,
        controls~,
      ),
    )
    let key = "authorization:" + server.id
    match self.operation {
      Starting(id) if id == server.id =>
        rows.push(
          row(
            key,
            text(
              locale,
              en="Starting authorization…",
              es="Iniciando autorización…",
              zh="正在发起授权…",
              tw="正在發起授權…",
              ja="認証を開始中…",
            ),
          ),
        )
      Changing(id) if id == server.id =>
        rows.push(
          row(
            key,
            text(
              locale,
              en="Updating…",
              es="Actualizando…",
              zh="正在更新…",
              tw="正在更新…",
              ja="更新中…",
            ),
          ),
        )
      Waiting(id, auth) if id == server.id =>
        rows.push(
          row(
            key,
            text(
              locale,
              en="Complete authorization",
              es="Completar autorización",
              zh="完成授权",
              tw="完成授權",
              ja="認証を完了",
            ),
            detail=if auth.code is Some(_) {
              text(
                locale,
                en="Enter this code on the authorization page. Awaiting approval…",
                es="Introduce este código en la página de autorización. Esperando aprobación…",
                zh="在授权页输入此码，等待确认…",
                tw="在授權頁輸入此碼，等待確認…",
                ja="認証ページでこのコードを入力し、承認を待っています…",
              )
            } else {
              text(
                locale,
                en="Authorize in a browser on the MoonBit 365 computer.",
                es="Autoriza en el navegador del equipo con MoonBit 365.",
                zh="请在运行 MoonBit 365 的电脑浏览器中完成授权。",
                tw="請在執行 MoonBit 365 的電腦瀏覽器中完成授權。",
                ja="MoonBit 365 の PC のブラウザーで認証を完了してください。",
              )
            },
            statuses=auth.code.map_or([], code => [Code(code)]),
            controls=[
              {
                action: Authorize(auth.url),
                label: text(
                  locale,
                  en="Open authorization page",
                  es="Abrir página de autorización",
                  zh="打开授权页面",
                  tw="開啟授權頁面",
                  ja="認証ページを開く",
                ),
                enabled: true,
              },
              {
                action: Cancel,
                label: text(
                  locale,
                  en="Cancel",
                  es="Cancelar",
                  zh="取消",
                  tw="取消",
                  ja="キャンセル",
                ),
                enabled: true,
              },
            ],
            stack=true,
          ),
        )
      _ => ()
    }
  }
  {
    heading: if cloud {
      "Cloud MCP"
    } else {
      "MCP"
    },
    rows,
    refresh: {
      action: Refresh,
      label: text(
        locale,
        en="Refresh",
        es="Actualizar",
        zh="刷新",
        tw="重新整理",
        ja="更新",
      ),
      enabled: idle,
    },
  }
}

///|
impl ToJson for Status with fn to_json(self) {
  let (kind, text) = match self {
    Status(value) => ("status", value)
    Success(value) => ("success", value)
    Error(value) => ("error", value)
    Code(value) => ("code", value)
  }
  { "kind": kind, "text": text }
}

///|
impl ToJson for Button with fn to_json(self) {
  {
    "id": self.action.id(),
    "label": self.label,
    "enabled": self.enabled,
    "kind": if self.action is Authorize(_) {
      "link"
    } else {
      "button"
    },
  }
}

///|
impl ToJson for Row with fn to_json(self) {
  {
    "id": self.id,
    "title": self.title,
    "detail": self.detail.map_or(Json::null(), Json::string),
    "statuses": self.statuses,
    "controls": self.controls,
  }
}

///|
pub fn[A] Form::native_rows(
  self : Form,
  form : @mobile_shell.Form[A],
  send : (Msg) -> A,
) -> Unit {
  form.section(self.heading)
  form.button(
    "connectors:refresh",
    self.refresh.label,
    send(Refresh),
    enabled=self.refresh.enabled,
  )
  for row in self.rows {
    // The native shell can present pending authorization separately from server status.
    form.items.push({
      "kind": "text",
      "id": row.id,
      "title": row.title,
      "detail": row.detail.unwrap_or(""),
    })
    for status in row.statuses {
      match status {
        Status(value) | Success(value) => form.text(value)
        Code(value) =>
          form.items.push({
            "kind": "text",
            "id": "connectors:code",
            "title": value,
          })
        Error(value) => form.text(value, error=true)
      }
    }
    for button in row.controls {
      match button.action.intent() {
        Send(msg) =>
          form.button(
            "connectors:" + button.action.id(),
            button.label,
            send(msg),
            enabled=button.enabled,
          )
        OpenAuthorization(url) =>
          if button.enabled {
            form.items.push({
              "kind": "link",
              "id": "connectors:authorize",
              "title": button.label,
              "url": url,
            })
          }
      }
    }
  }
}

///|
pub impl ToJson for Form with fn to_json(self) {
  { "heading": self.heading, "refresh": self.refresh, "rows": self.rows }
}
