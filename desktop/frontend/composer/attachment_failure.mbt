///|
#derive(Eq)
pub(all) enum AttachmentFailure {
  Cloud(@cloud_client.Failure)
  Bridge(@interop.BridgeProblem)
  Image(@image_input.Failure)
  WorkspaceRequired
}

///|
fn AttachmentFailure::text(
  self : AttachmentFailure,
  locale : @i18n.Locale,
) -> String {
  match self {
    Cloud(failure) => failure.text(locale)
    Bridge(problem) => problem.text(locale)
    Image(failure) => failure.text(locale)
    WorkspaceRequired =>
      match locale {
        English => "Choose a workspace before attaching files"
        SimplifiedChinese => "请先选择工作区，再添加文件附件"
        TraditionalChinese => "請先選擇工作區，再新增檔案附件"
        Japanese =>
          "ファイルを添付する前にワークスペースを選択してください"
        Spanish => "Elige un espacio de trabajo antes de adjuntar archivos"
      }
  }
}
