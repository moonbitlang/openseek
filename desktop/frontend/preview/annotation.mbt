///|
#derive(Eq)
pub(all) enum Annotation {
  Idle
  Selecting
  Failed(String)
}

///|
pub(all) enum AnnotationMsg {
  Start
  Cancel
  Picked(request~ : String, Result[@protocol.BrowserPickReply, String])
}

///|
fn annotation_text(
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
pub fn annotation_button(
  locale~ : @i18n.Locale,
  state : Annotation,
  emit : @cmd.Emit[AnnotationMsg],
) -> @html.Html {
  let active = state is Selecting
  let label = if active {
    annotation_text(
      locale,
      en="Exit annotation mode (Esc)",
      es="Salir del modo de anotación (Esc)",
      zh="退出标注模式（Esc）",
      tw="退出標註模式（Esc）",
      ja="注釈モードを終了（Esc）",
    )
  } else {
    annotation_text(
      locale,
      en="Enter annotation mode",
      es="Entrar en modo de anotación",
      zh="进入标注模式",
      tw="進入標註模式",
      ja="注釈モードに入る",
    )
  }
  @html.button(
    class=if active {
      "browser-nav-button browser-annotate active"
    } else {
      "browser-nav-button browser-annotate"
    },
    title=label,
    attrs=@html.Attrs::build()
      .aria_label(label)
      .aria_pressed(active.to_string()),
    on_click=emit(if active { Cancel } else { Start }),
    @icons.icon(@icons.icon_comment),
  )
}

///|
pub fn annotation_view(
  locale~ : @i18n.Locale,
  state : Annotation,
  emit : @cmd.Emit[AnnotationMsg],
) -> @html.Html {
  let children : Array[@html.Html] = match state {
    Idle | Selecting => []
    Failed(message) =>
      [
        @html.span(message),
        @html.button(
          on_click=emit(Start),
          annotation_text(
            locale,
            en="Try again",
            es="Reintentar",
            zh="重试",
            tw="重試",
            ja="再試行",
          ),
        ),
        @html.button(
          on_click=emit(Cancel),
          annotation_text(
            locale,
            en="Dismiss",
            es="Cerrar",
            zh="关闭",
            tw="關閉",
            ja="閉じる",
          ),
        ),
      ]
  }
  @html.div(
    class=if !(state is Failed(_)) {
      "browser-annotation hidden"
    } else {
      "browser-annotation"
    },
    children,
  )
}

///|
pub extend Annotation with Eq::{equal, not_equal}
