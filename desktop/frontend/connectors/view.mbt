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
pub fn view(
  emit : @cmd.Emit[Msg],
  state : State,
  locale : @i18n.Locale,
  cloud~ : Bool = false,
) -> @html.Html {
  let busy = !(state.operation is Idle)
  let rows : Map[String, @html.Html] = Map([])
  if state.error is Some(error) {
    rows["error"] = @ui.form_row(
      text(
        locale,
        en="Authorization failed",
        es="Error de autorización",
        zh="授权失败",
        tw="授權失敗",
        ja="認証に失敗しました",
      ),
      [@html.span(class="form-row-status danger", error)],
      stack=true,
    )
  }
  if state.operation is Loading {
    rows["loading"] = @ui.form_row(
      text(
        locale,
        en="Loading…",
        es="Cargando…",
        zh="加载中…",
        tw="載入中…",
        ja="読み込み中…",
      ),
      [],
    )
  }
  if state.is_empty() {
    rows["empty"] = @ui.form_row(
      text(
        locale,
        en="No MCP servers found in installed skills.",
        es="No se encontraron servidores MCP en las habilidades instaladas.",
        zh="已安装的技能中没有 MCP 服务器。",
        tw="已安裝的技能中沒有 MCP 伺服器。",
        ja="インストール済みスキルに MCP サーバーが見つかりません。",
      ),
      [],
    )
  }
  for row in state.rows {
    let controls : Array[@html.Html] = []
    if row.error is Some(error) {
      controls.push(@html.span(class="form-row-status danger", error))
    }
    if row.auth == "oauth" {
      if row.error is None {
        controls.push(
          @html.span(
            class=if row.connected {
              "form-row-status success"
            } else {
              "form-row-status"
            },
            if row.connected && cloud {
              text(
                locale,
                en="Connected to Cloud",
                es="Conectado a Cloud",
                zh="已连接到 Cloud",
                tw="已連線至 Cloud",
                ja="Cloud に接続済み",
              )
            } else if row.connected {
              text(
                locale,
                en="Authorized on this computer",
                es="Autorizado en este equipo",
                zh="已在这台电脑上授权",
                tw="已在這台電腦上授權",
                ja="このコンピューターで認証済み",
              )
            } else {
              text(
                locale,
                en="Not authorized",
                es="No autorizado",
                zh="未授权",
                tw="未授權",
                ja="未認証",
              )
            },
          ),
        )
      }
      controls.push(
        @html.button(
          class="button",
          disabled=busy,
          on_click=emit(Connect(row.id)),
          if row.connected || row.error is Some(_) {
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
        ),
      )
      if row.connected || row.error is Some(_) {
        controls.push(
          @html.button(
            class="button secondary",
            disabled=busy,
            on_click=emit(Disconnect(row.id)),
            text(
              locale,
              en="Disconnect",
              es="Desconectar",
              zh="断开授权",
              tw="中斷授權",
              ja="認証を解除",
            ),
          ),
        )
      }
    } else if row.error is None {
      controls.push(
        @html.span(
          class="form-row-status",
          if row.auth == "helper" {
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
    rows["server:" + row.id] = @ui.form_row(
      row.name,
      controls,
      desc=text(
          locale,
          en="Skill: ",
          es="Habilidad: ",
          zh="技能：",
          tw="技能：",
          ja="スキル：",
        ) +
        row.skill,
    )
    match state.operation {
      Starting(id) if id == row.id =>
        rows["authorization:" + id] = @ui.form_row(
          text(
            locale,
            en="Starting authorization…",
            es="Iniciando autorización…",
            zh="正在发起授权…",
            tw="正在發起授權…",
            ja="認証を開始中…",
          ),
          [],
        )
      Changing(id) if id == row.id =>
        rows["authorization:" + id] = @ui.form_row(
          text(
            locale,
            en="Updating…",
            es="Actualizando…",
            zh="正在更新…",
            tw="正在更新…",
            ja="更新中…",
          ),
          [],
        )
      Waiting(id, authorization) if id == row.id =>
        rows["authorization:" + id] = @ui.form_row(
          text(
            locale,
            en="Complete authorization",
            es="Completar autorización",
            zh="完成授权",
            tw="完成授權",
            ja="認証を完了",
          ),
          [
            if authorization.code is Some(code) {
              @html.code(class="form-row-status", code)
            } else {
              @html.nothing
            },
            @html.a(
              class="button",
              href=authorization.url,
              target=Blank,
              rel="noopener noreferrer",
              text(
                locale,
                en="Open authorization page",
                es="Abrir página de autorización",
                zh="打开授权页面",
                tw="開啟授權頁面",
                ja="認証ページを開く",
              ),
            ),
            @html.button(
              class="button secondary",
              on_click=emit(Cancel),
              text(
                locale,
                en="Cancel",
                es="Cancelar",
                zh="取消",
                tw="取消",
                ja="キャンセル",
              ),
            ),
          ],
          desc=if authorization.code is Some(_) {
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
          stack=true,
        )
      _ => ()
    }
  }
  @ui.form_section(
    icon=@icons.icon_plug,
    if cloud {
      "Cloud MCP"
    } else {
      "MCP"
    },
    rows,
    actions=[
      @html.button(
        class="button",
        disabled=busy,
        on_click=emit(Refresh),
        text(
          locale,
          en="Refresh",
          es="Actualizar",
          zh="刷新",
          tw="重新整理",
          ja="更新",
        ),
      ),
    ],
  )
}
