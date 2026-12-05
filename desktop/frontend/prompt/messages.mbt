///|
priv enum Message {
  MoonBitGuide
  AdditionalPrompt
  AdditionalPromptDescription
  CustomPrompt
  SavePrompt
  UnsavedChanges
  Saving
}

///|
fn text(locale : @i18n.Locale, message : Message) -> String {
  match (locale, message) {
    (English, SavePrompt) => "Save changes"
    (SimplifiedChinese, SavePrompt) => "保存更改"
    (TraditionalChinese, SavePrompt) => "儲存變更"
    (Japanese, SavePrompt) => "変更を保存"
    (Spanish, SavePrompt) => "Guardar cambios"
    (English, UnsavedChanges) => "You have unsaved changes"
    (SimplifiedChinese, UnsavedChanges) => "有未保存的更改"
    (TraditionalChinese, UnsavedChanges) => "有尚未儲存的變更"
    (Japanese, UnsavedChanges) => "未保存の変更があります"
    (Spanish, UnsavedChanges) => "Hay cambios sin guardar"
    (English, Saving) => "Saving…"
    (SimplifiedChinese, Saving) => "正在保存…"
    (TraditionalChinese, Saving) => "儲存中…"
    (Japanese, Saving) => "保存中…"
    (Spanish, Saving) => "Guardando…"
    (English, MoonBitGuide) => "MoonBit guide"
    (SimplifiedChinese, MoonBitGuide) => "MoonBit 指南"
    (TraditionalChinese, MoonBitGuide) => "MoonBit 指南"
    (Japanese, MoonBitGuide) => "MoonBit ガイド"
    (Spanish, MoonBitGuide) => "Guía de MoonBit"
    (English, AdditionalPrompt) => "Additional prompt"
    (SimplifiedChinese, AdditionalPrompt) => "附加提示词"
    (TraditionalChinese, AdditionalPrompt) => "附加提示詞"
    (Japanese, AdditionalPrompt) => "追加プロンプト"
    (Spanish, AdditionalPrompt) => "Instrucciones adicionales"
    (English, CustomPrompt) => "Custom prompt"
    (SimplifiedChinese, CustomPrompt) => "自定义提示词"
    (TraditionalChinese, CustomPrompt) => "自訂提示詞"
    (Japanese, CustomPrompt) => "カスタムプロンプト"
    (Spanish, CustomPrompt) => "Instrucciones personalizadas"
    (English, AdditionalPromptDescription) =>
      "Appended to the system prompt for new conversations on this host."
    (SimplifiedChinese, AdditionalPromptDescription) =>
      "附加到新对话的系统提示词末尾（按当前主机保存并共享）。"
    (TraditionalChinese, AdditionalPromptDescription) =>
      "附加到新對話的系統提示詞末尾（依目前主機儲存並共用）。"
    (Japanese, AdditionalPromptDescription) =>
      "このホストの新しい会話のシステムプロンプトの末尾に追加されます。"
    (Spanish, AdditionalPromptDescription) =>
      "Se añade al final de las instrucciones del sistema para las nuevas conversaciones en este host."
  }
}
