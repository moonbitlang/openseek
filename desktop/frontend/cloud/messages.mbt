///|
#derive(Eq)
pub(all) enum Notice {
  Failure(@cloud_client.Failure)
  EngineDetail(String)
  OperationRejected(String)
  ControlRejected(String)
  AnswerRejected(String)
  SettingsSaveRaced
  DeleteWhileGenerating
  AdditionalInputNotApplied
}

///|
pub extend Notice with Eq::{equal, not_equal}

///|
pub fn Notice::text(self : Notice, locale : @i18n.Locale) -> String {
  match (locale, self) {
    (_, Failure(failure)) => failure.text(locale)
    (_, EngineDetail(detail)) => detail
    (English, OperationRejected(reason)) =>
      "Cloud rejected the operation: \{reason}"
    (SimplifiedChinese, OperationRejected(reason)) =>
      "云端拒绝了此操作：\{reason}"
    (TraditionalChinese, OperationRejected(reason)) =>
      "雲端拒絕了此操作：\{reason}"
    (Japanese, OperationRejected(reason)) =>
      "クラウドが操作を拒否しました：\{reason}"
    (Spanish, OperationRejected(reason)) =>
      "Cloud rechazó la operación: \{reason}"
    (English, ControlRejected(reason)) =>
      "Cloud rejected the operation: \{reason}."
    (SimplifiedChinese, ControlRejected(reason)) =>
      "云端拒绝了此操作：\{reason}。"
    (TraditionalChinese, ControlRejected(reason)) =>
      "雲端拒絕了此操作：\{reason}。"
    (Japanese, ControlRejected(reason)) =>
      "クラウドが操作を拒否しました：\{reason}。"
    (Spanish, ControlRejected(reason)) =>
      "Cloud rechazó la operación: \{reason}."
    (English, AnswerRejected(reason)) =>
      "Cloud did not accept the answer: \{reason}."
    (SimplifiedChinese, AnswerRejected(reason)) =>
      "云端未接受此答复：\{reason}。"
    (TraditionalChinese, AnswerRejected(reason)) =>
      "雲端未接受此答覆：\{reason}。"
    (Japanese, AnswerRejected(reason)) =>
      "クラウドが回答を受け付けませんでした：\{reason}。"
    (Spanish, AnswerRejected(reason)) =>
      "Cloud no aceptó la respuesta: \{reason}."
    (English, SettingsSaveRaced) =>
      "Session became busy before saving. Try again when idle."
    (SimplifiedChinese, SettingsSaveRaced) =>
      "保存前会话已忙，请空闲后重选。"
    (TraditionalChinese, SettingsSaveRaced) =>
      "儲存前對話已忙，請閒置後重選。"
    (Japanese, SettingsSaveRaced) =>
      "保存前にセッションがビジーになりました。待機中になってからやり直してください。"
    (Spanish, SettingsSaveRaced) =>
      "La sesión se ocupó antes de guardar. Inténtalo cuando esté inactiva."
    (English, DeleteWhileGenerating) =>
      "This conversation is generating. Try deleting it after it finishes."
    (SimplifiedChinese, DeleteWhileGenerating) =>
      "此对话正在生成回复。请在生成结束后重试删除。"
    (TraditionalChinese, DeleteWhileGenerating) =>
      "此對話正在產生回覆。請在產生作業結束後重試刪除。"
    (Japanese, DeleteWhileGenerating) =>
      "この会話は生成中です。生成終了後に削除を再試行してください。"
    (Spanish, DeleteWhileGenerating) =>
      "Esta conversación está generando una respuesta. Intenta eliminarla cuando termine."
    (English, AdditionalInputNotApplied) =>
      "The additional input was not applied."
    (SimplifiedChinese, AdditionalInputNotApplied) =>
      "补充输入未被应用。"
    (TraditionalChinese, AdditionalInputNotApplied) =>
      "補充輸入未套用。"
    (Japanese, AdditionalInputNotApplied) =>
      "追加入力は適用されませんでした。"
    (Spanish, AdditionalInputNotApplied) =>
      "No se aplicó la entrada adicional."
  }
}
