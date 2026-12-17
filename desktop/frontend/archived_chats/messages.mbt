// Feature-owned UI messages; all built-in languages are exhaustive.

///|
/// Chrome of the archived-conversations tab; never user-authored titles.
pub(all) enum Message {
  Title
  Description
  ArchivedCount(Int32)
  Filter
  Chats
  Other
  Empty
  NoMatches
  Restore
  Delete
  CloudBadge
}

///|
pub fn text(locale : @i18n.Locale, message : Message) -> String {
  match (locale, message) {
    (English, Title) => "Archived conversations"
    (Spanish, Title) => "Conversaciones archivadas"
    (SimplifiedChinese, Title) => "已归档对话"
    (TraditionalChinese, Title) => "已歸檔對話"
    (Japanese, Title) => "アーカイブ済みの会話"
    (English, Description) =>
      "Hidden from the sidebar. Restore anytime or delete permanently."
    (Spanish, Description) =>
      "Ocultas de la barra lateral. Restáuralas cuando quieras o elimínalas."
    (SimplifiedChinese, Description) =>
      "已从侧边栏隐藏，可随时恢复或永久删除。"
    (TraditionalChinese, Description) =>
      "已從側邊欄隱藏，可隨時還原或永久刪除。"
    (Japanese, Description) =>
      "サイドバーから非表示です。いつでも復元・完全削除できます。"
    (English, ArchivedCount(count)) =>
      if count == 1 {
        "1 archived conversation"
      } else {
        "\{count} archived conversations"
      }
    (Spanish, ArchivedCount(count)) =>
      if count == 1 {
        "1 conversación archivada"
      } else {
        "\{count} conversaciones archivadas"
      }
    (SimplifiedChinese, ArchivedCount(count)) => "\{count} 个已归档对话"
    (TraditionalChinese, ArchivedCount(count)) => "\{count} 個已歸檔對話"
    (Japanese, ArchivedCount(count)) =>
      "アーカイブ済みのチャット \{count} 件"
    (English, Filter) => "Filter archived chats"
    (Spanish, Filter) => "Filtrar conversaciones archivadas"
    (SimplifiedChinese, Filter) => "筛选已归档对话"
    (TraditionalChinese, Filter) => "篩選已歸檔對話"
    (Japanese, Filter) => "アーカイブ済みチャットを絞り込む"
    (English, Chats) => "Chats"
    (Spanish, Chats) => "Conversaciones"
    (SimplifiedChinese, Chats) => "对话"
    (TraditionalChinese, Chats) => "對話"
    (Japanese, Chats) => "チャット"
    (English, Other) => "No project"
    (Spanish, Other) => "Sin proyecto"
    (SimplifiedChinese, Other) => "无项目"
    (TraditionalChinese, Other) => "無專案"
    (Japanese, Other) => "プロジェクトなし"
    (English, Empty) => "No archived chats."
    (Spanish, Empty) => "No hay conversaciones archivadas."
    (SimplifiedChinese, Empty) => "没有已归档的对话。"
    (TraditionalChinese, Empty) => "沒有已歸檔的對話。"
    (Japanese, Empty) =>
      "アーカイブ済みのチャットはありません。"
    (English, NoMatches) => "No archived chats match."
    (Spanish, NoMatches) => "Ninguna conversación archivada coincide."
    (SimplifiedChinese, NoMatches) => "没有匹配的已归档对话。"
    (TraditionalChinese, NoMatches) => "沒有符合的已歸檔對話。"
    (Japanese, NoMatches) =>
      "一致するアーカイブ済みチャットはありません。"
    (English, Restore) => "Restore"
    (Spanish, Restore) => "Restaurar"
    (SimplifiedChinese, Restore) => "恢复"
    (TraditionalChinese, Restore) => "還原"
    (Japanese, Restore) => "復元"
    (English, Delete) => "Delete"
    (Spanish, Delete) => "Eliminar"
    (SimplifiedChinese, Delete) => "删除"
    (TraditionalChinese, Delete) => "刪除"
    (Japanese, Delete) => "削除"
    (_, CloudBadge) => "Cloud"
  }
}
