///|
priv enum DynamicMessage {
  DReviewedFiles(Int32, Int32)
  DLoadingDiff(String)
  DDeletedWithoutBaseline(String)
  DDeletedOnDisk(String)
  DBinaryFile(String)
  DLargeFile(String)
  DBinaryHistoryFile(String)
  DLargeHistoryFile(String)
  DLoadingBaseline(String)
  DBinaryBaseline(String)
  DLargeBaseline(String)
  DBaselineFailed(String, String)
  DReadFailed(String, String)
  DLoadingHistoryDiff(String)
  DHistoryDiffFailed(String, String)
  DHistoryFailed(String)
  DLoadMoreFailed(String)
  DCommitFailed(String)
  DOpenHistoryDiff(String)
  DChangesFailed(String)
  DShowFiles(String)
  DFilePosition(String, String)
  DHunkPosition(String, String)
  DChangePosition(String, String)
  DFolderFailed(String)
  DFilesIn(String)
  DShowingFiles(String, String)
  DTopLevel(String)
  DExpand(String)
  DCollapse(String)
  DIgnoredChanges(String)
}

///|
fn is_closing_delimiter(ch : Char) -> Bool {
  match ch {
    '"' | '\'' | ')' | ']' | '”' | '’' | '」' | '』' | '）' | '】' =>
      true
    _ => false
  }
}

///|
fn is_sentence_terminator(ch : Char) -> Bool {
  match ch {
    '.' | '。' | '!' | '！' | '?' | '？' | '…' => true
    _ => false
  }
}

///|
fn with_sentence_end(text : String, mark : String) -> String {
  let trimmed = text.trim()
  if trimmed.is_empty() {
    return ""
  }
  let chars = trimmed.to_array()
  let mut idx = chars.length() - 1
  while idx > 0 && is_closing_delimiter(chars[idx]) {
    idx -= 1
  }
  if is_sentence_terminator(chars[idx]) {
    trimmed.to_owned()
  } else {
    "\{trimmed}\{mark}"
  }
}

///|
fn with_failure_detail(
  prefix : String,
  colon : String,
  mark : String,
  detail : String,
) -> String {
  let ended = with_sentence_end(detail, mark)
  if ended.is_empty() {
    "\{prefix}\{mark}"
  } else {
    "\{prefix}\{colon}\{ended}"
  }
}

///|
fn dynamic_text(locale : @i18n.Locale, message : DynamicMessage) -> String {
  match (locale, message) {
    (English, DReviewedFiles(reviewed, total)) =>
      "\{reviewed} / \{total} reviewed"
    (SimplifiedChinese, DReviewedFiles(reviewed, total)) =>
      "已审阅 \{reviewed} / \{total}"
    (TraditionalChinese, DReviewedFiles(reviewed, total)) =>
      "已審閱 \{reviewed} / \{total}"
    (Japanese, DReviewedFiles(reviewed, total)) =>
      "\{reviewed} / \{total} レビュー済み"
    (Spanish, DReviewedFiles(reviewed, total)) =>
      "\{reviewed} / \{total} revisados"
    (English, DDeletedWithoutBaseline(name)) =>
      "\{name} was deleted and has no review baseline to preview."
    (Spanish, DDeletedWithoutBaseline(name)) =>
      "Se eliminó \{name} y no tiene una base de revisión que previsualizar."
    (SimplifiedChinese, DDeletedWithoutBaseline(name)) =>
      "\{name} 已删除，且没有可预览的审阅基准。"
    (TraditionalChinese, DDeletedWithoutBaseline(name)) =>
      "\{name} 已刪除，且沒有可預覽的審閱基準。"
    (Japanese, DDeletedWithoutBaseline(name)) =>
      "\{name} は削除されており、プレビューできるレビュー基準がありません。"
    (English, DDeletedOnDisk(name)) => "\{name} was deleted on disk."
    (Spanish, DDeletedOnDisk(name)) => "Se eliminó \{name} del disco."
    (SimplifiedChinese, DDeletedOnDisk(name)) => "\{name} 已从磁盘删除。"
    (TraditionalChinese, DDeletedOnDisk(name)) =>
      "\{name} 已從磁碟刪除。"
    (Japanese, DDeletedOnDisk(name)) =>
      "\{name} はディスクから削除されました。"
    (English, DBinaryFile(name)) =>
      "\{name} is a binary file and cannot be previewed."
    (Spanish, DBinaryFile(name)) =>
      "\{name} es un archivo binario y no se puede previsualizar."
    (SimplifiedChinese, DBinaryFile(name)) =>
      "\{name} 是二进制文件，无法预览。"
    (TraditionalChinese, DBinaryFile(name)) =>
      "\{name} 是二進位檔案，無法預覽。"
    (Japanese, DBinaryFile(name)) =>
      "\{name} はバイナリファイルのためプレビューできません。"
    (English, DLargeFile(name)) => "\{name} is too large to preview."
    (Spanish, DLargeFile(name)) =>
      "\{name} es demasiado grande para previsualizarlo."
    (SimplifiedChinese, DLargeFile(name)) => "\{name} 过大，无法预览。"
    (TraditionalChinese, DLargeFile(name)) => "\{name} 過大，無法預覽。"
    (Japanese, DLargeFile(name)) =>
      "\{name} は大きすぎるためプレビューできません。"
    (English, DBinaryHistoryFile(name)) =>
      "\{name} is binary at this revision and cannot be previewed."
    (Spanish, DBinaryHistoryFile(name)) =>
      "\{name} es binario en esta revisión y no se puede previsualizar."
    (SimplifiedChinese, DBinaryHistoryFile(name)) =>
      "\{name} 在此版本中是二进制文件，无法预览。"
    (TraditionalChinese, DBinaryHistoryFile(name)) =>
      "\{name} 在此版本中是二進位檔案，無法預覽。"
    (Japanese, DBinaryHistoryFile(name)) =>
      "このリビジョンの \{name} はバイナリファイルのためプレビューできません。"
    (English, DLargeHistoryFile(name)) =>
      "\{name} is too large at this revision to preview."
    (Spanish, DLargeHistoryFile(name)) =>
      "\{name} es demasiado grande en esta revisión para previsualizarlo."
    (SimplifiedChinese, DLargeHistoryFile(name)) =>
      "\{name} 在此版本中过大，无法预览。"
    (TraditionalChinese, DLargeHistoryFile(name)) =>
      "\{name} 在此版本中過大，無法預覽。"
    (Japanese, DLargeHistoryFile(name)) =>
      "このリビジョンの \{name} は大きすぎるためプレビューできません。"
    (English, DLoadingDiff(p0)) => "Loading diff for \{p0}…"
    (Spanish, DLoadingDiff(p0)) => "Cargando diferencias de \{p0}…"
    (SimplifiedChinese, DLoadingDiff(p0)) => "正在加载 \{p0} 的差异…"
    (TraditionalChinese, DLoadingDiff(p0)) => "正在載入 \{p0} 的差異…"
    (Japanese, DLoadingDiff(p0)) => "\{p0} の差分を読み込み中…"
    (English, DLoadingBaseline(p0)) =>
      "Loading the review baseline for \{p0}…"
    (Spanish, DLoadingBaseline(p0)) =>
      "Cargando la base de revisión de \{p0}…"
    (SimplifiedChinese, DLoadingBaseline(p0)) =>
      "正在加载 \{p0} 的审阅基准…"
    (TraditionalChinese, DLoadingBaseline(p0)) =>
      "正在載入 \{p0} 的審閱基準…"
    (Japanese, DLoadingBaseline(p0)) =>
      "\{p0} のレビュー基準を読み込み中…"
    (English, DBinaryBaseline(p0)) =>
      "The review baseline for \{p0} is binary and cannot be previewed."
    (Spanish, DBinaryBaseline(p0)) =>
      "La base de revisión de \{p0} es binaria y no se puede previsualizar."
    (SimplifiedChinese, DBinaryBaseline(p0)) =>
      "\{p0} 的审阅基准为二进制文件，无法预览。"
    (TraditionalChinese, DBinaryBaseline(p0)) =>
      "\{p0} 的審閱基準為二進位檔案，無法預覽。"
    (Japanese, DBinaryBaseline(p0)) =>
      "\{p0} のレビュー基準はバイナリファイルのためプレビューできません。"
    (English, DLargeBaseline(p0)) =>
      "The review baseline for \{p0} is too large to preview."
    (Spanish, DLargeBaseline(p0)) =>
      "La base de revisión de \{p0} es demasiado grande para previsualizarla."
    (SimplifiedChinese, DLargeBaseline(p0)) =>
      "\{p0} 的审阅基准过大，无法预览。"
    (TraditionalChinese, DLargeBaseline(p0)) =>
      "\{p0} 的審閱基準過大，無法預覽。"
    (Japanese, DLargeBaseline(p0)) =>
      "\{p0} のレビュー基準は大きすぎるためプレビューできません。"
    (English, DBaselineFailed(p0, p1)) =>
      with_failure_detail(
        "Could not load the review baseline for \{p0}",
        ": ",
        ".",
        p1,
      )
    (Spanish, DBaselineFailed(p0, p1)) =>
      with_failure_detail(
        "No se pudo cargar la base de revisión de \{p0}",
        ": ",
        ".",
        p1,
      )
    (SimplifiedChinese, DBaselineFailed(p0, p1)) =>
      with_failure_detail(
        "无法加载 \{p0} 的审阅基准",
        "：",
        "。",
        p1,
      )
    (TraditionalChinese, DBaselineFailed(p0, p1)) =>
      with_failure_detail(
        "無法載入 \{p0} 的審閱基準",
        "：",
        "。",
        p1,
      )
    (Japanese, DBaselineFailed(p0, p1)) =>
      with_failure_detail(
        "\{p0} のレビュー基準を読み込めません",
        "：",
        "。",
        p1,
      )
    (English, DReadFailed(p0, p1)) =>
      with_failure_detail("Could not read \{p0}", ": ", ".", p1)
    (Spanish, DReadFailed(p0, p1)) =>
      with_failure_detail("No se pudo leer \{p0}", ": ", ".", p1)
    (SimplifiedChinese, DReadFailed(p0, p1)) =>
      with_failure_detail("无法读取 \{p0}", "：", "。", p1)
    (TraditionalChinese, DReadFailed(p0, p1)) =>
      with_failure_detail("無法讀取 \{p0}", "：", "。", p1)
    (Japanese, DReadFailed(p0, p1)) =>
      with_failure_detail("\{p0} を読み取れません", "：", "。", p1)
    (English, DLoadingHistoryDiff(p0)) => "Loading historical diff for \{p0}…"
    (Spanish, DLoadingHistoryDiff(p0)) =>
      "Cargando diferencias históricas de \{p0}…"
    (SimplifiedChinese, DLoadingHistoryDiff(p0)) =>
      "正在加载 \{p0} 的历史差异…"
    (TraditionalChinese, DLoadingHistoryDiff(p0)) =>
      "正在載入 \{p0} 的歷史差異…"
    (Japanese, DLoadingHistoryDiff(p0)) =>
      "\{p0} の履歴差分を読み込み中…"
    (English, DHistoryDiffFailed(p0, p1)) =>
      with_failure_detail(
        "Could not load historical diff for \{p0}",
        ": ",
        ".",
        p1,
      )
    (Spanish, DHistoryDiffFailed(p0, p1)) =>
      with_failure_detail(
        "No se pudieron cargar las diferencias históricas de \{p0}",
        ": ",
        ".",
        p1,
      )
    (SimplifiedChinese, DHistoryDiffFailed(p0, p1)) =>
      with_failure_detail(
        "无法加载 \{p0} 的历史差异",
        "：",
        "。",
        p1,
      )
    (TraditionalChinese, DHistoryDiffFailed(p0, p1)) =>
      with_failure_detail(
        "無法載入 \{p0} 的歷史差異",
        "：",
        "。",
        p1,
      )
    (Japanese, DHistoryDiffFailed(p0, p1)) =>
      with_failure_detail(
        "\{p0} の履歴差分を読み込めません",
        "：",
        "。",
        p1,
      )
    (English, DHistoryFailed(p0)) =>
      with_failure_detail("Could not load Git history", ": ", ".", p0)
    (Spanish, DHistoryFailed(p0)) =>
      with_failure_detail(
        "No se pudo cargar el historial de Git", ": ", ".", p0,
      )
    (SimplifiedChinese, DHistoryFailed(p0)) =>
      with_failure_detail("无法加载 Git 历史", "：", "。", p0)
    (TraditionalChinese, DHistoryFailed(p0)) =>
      with_failure_detail("無法載入 Git 歷史", "：", "。", p0)
    (Japanese, DHistoryFailed(p0)) =>
      with_failure_detail(
        "Git 履歴を読み込めません", "：", "。", p0,
      )
    (English, DLoadMoreFailed(p0)) => "Could not load more: \{p0}"
    (Spanish, DLoadMoreFailed(p0)) => "No se pudo cargar más: \{p0}"
    (SimplifiedChinese, DLoadMoreFailed(p0)) => "无法加载更多：\{p0}"
    (TraditionalChinese, DLoadMoreFailed(p0)) => "無法載入更多：\{p0}"
    (Japanese, DLoadMoreFailed(p0)) =>
      "追加の項目を読み込めません：\{p0}"
    (English, DCommitFailed(p0)) =>
      with_failure_detail("Could not load this commit", ": ", ".", p0)
    (Spanish, DCommitFailed(p0)) =>
      with_failure_detail("No se pudo cargar este commit", ": ", ".", p0)
    (SimplifiedChinese, DCommitFailed(p0)) =>
      with_failure_detail("无法加载此提交", "：", "。", p0)
    (TraditionalChinese, DCommitFailed(p0)) =>
      with_failure_detail("無法載入此提交", "：", "。", p0)
    (Japanese, DCommitFailed(p0)) =>
      with_failure_detail(
        "このコミットを読み込めません", "：", "。", p0,
      )
    (English, DOpenHistoryDiff(p0)) => "Open historical diff for \{p0}"
    (Spanish, DOpenHistoryDiff(p0)) => "Abrir diferencias históricas de \{p0}"
    (SimplifiedChinese, DOpenHistoryDiff(p0)) => "打开 \{p0} 的历史差异"
    (TraditionalChinese, DOpenHistoryDiff(p0)) => "開啟 \{p0} 的歷史差異"
    (Japanese, DOpenHistoryDiff(p0)) => "\{p0} の履歴差分を開く"
    (English, DChangesFailed(p0)) =>
      "\{with_failure_detail("Could not load changed files", ": ", ".", p0)} Click Changes to retry."
    (Spanish, DChangesFailed(p0)) =>
      "\{with_failure_detail("No se pudieron cargar los archivos modificados", ": ", ".", p0)} Haz clic en Cambios para reintentar."
    (SimplifiedChinese, DChangesFailed(p0)) =>
      "\{with_failure_detail("无法加载更改的文件", "：", "。", p0)}点击“更改”重试。"
    (TraditionalChinese, DChangesFailed(p0)) =>
      "\{with_failure_detail("無法載入更改的檔案", "：", "。", p0)}點選“更改”重試。"
    (Japanese, DChangesFailed(p0)) =>
      "\{with_failure_detail("変更したファイルを読み込めません", "：", "。", p0)}「変更」をクリックして再試行してください。"
    (English, DShowFiles(p0)) => "Show files in \{p0}"
    (Spanish, DShowFiles(p0)) => "Mostrar archivos de \{p0}"
    (SimplifiedChinese, DShowFiles(p0)) => "显示 \{p0} 中的文件"
    (TraditionalChinese, DShowFiles(p0)) => "顯示 \{p0} 中的檔案"
    (Japanese, DShowFiles(p0)) => "\{p0} 内のファイルを表示"
    (English, DFilePosition(p0, p1)) => "File \{p0} of \{p1}"
    (Spanish, DFilePosition(p0, p1)) => "Archivo \{p0} de \{p1}"
    (SimplifiedChinese, DFilePosition(p0, p1)) => "第 \{p0}/\{p1} 个文件"
    (TraditionalChinese, DFilePosition(p0, p1)) => "第 \{p0}/\{p1} 個檔案"
    (Japanese, DFilePosition(p0, p1)) => "ファイル \{p0}/\{p1}"
    (English, DHunkPosition(p0, p1)) => "Hunk \{p0} of \{p1}"
    (Spanish, DHunkPosition(p0, p1)) => "Bloque \{p0} de \{p1}"
    (SimplifiedChinese, DHunkPosition(p0, p1)) => "第 \{p0}/\{p1} 个差异块"
    (TraditionalChinese, DHunkPosition(p0, p1)) =>
      "第 \{p0}/\{p1} 個差異塊"
    (Japanese, DHunkPosition(p0, p1)) => "差分ブロック \{p0}/\{p1}"
    (English, DChangePosition(p0, p1)) => "Change \{p0} of \{p1}"
    (Spanish, DChangePosition(p0, p1)) => "Cambio \{p0} de \{p1}"
    (SimplifiedChinese, DChangePosition(p0, p1)) => "第 \{p0}/\{p1} 处更改"
    (TraditionalChinese, DChangePosition(p0, p1)) => "第 \{p0}/\{p1} 處更改"
    (Japanese, DChangePosition(p0, p1)) => "変更 \{p0}/\{p1}"
    (English, DFolderFailed(p0)) => "Could not load this folder: \{p0}"
    (Spanish, DFolderFailed(p0)) => "No se pudo cargar esta carpeta: \{p0}"
    (SimplifiedChinese, DFolderFailed(p0)) => "无法加载此文件夹：\{p0}"
    (TraditionalChinese, DFolderFailed(p0)) =>
      "無法載入此資料夾：\{p0}"
    (Japanese, DFolderFailed(p0)) =>
      "このフォルダーを読み込めません：\{p0}"
    (English, DFilesIn(p0)) => "Files in \{p0}"
    (Spanish, DFilesIn(p0)) => "Archivos de \{p0}"
    (SimplifiedChinese, DFilesIn(p0)) => "\{p0} 中的文件"
    (TraditionalChinese, DFilesIn(p0)) => "\{p0} 中的檔案"
    (Japanese, DFilesIn(p0)) => "\{p0} 内のファイル"
    (English, DShowingFiles(p0, p1)) => "Showing \{p0} of \{p1} files"
    (Spanish, DShowingFiles(p0, p1)) => "Mostrando \{p0} de \{p1} archivos"
    (SimplifiedChinese, DShowingFiles(p0, p1)) => "显示 \{p0}/\{p1} 个文件"
    (TraditionalChinese, DShowingFiles(p0, p1)) =>
      "顯示 \{p0}/\{p1} 個檔案"
    (Japanese, DShowingFiles(p0, p1)) => "\{p0}/\{p1} ファイルを表示"
    (English, DTopLevel(p0)) => "Top-level #\{p0}"
    (Spanish, DTopLevel(p0)) => "Nivel superior n.º \{p0}"
    (SimplifiedChinese, DTopLevel(p0)) => "顶层声明 #\{p0}"
    (TraditionalChinese, DTopLevel(p0)) => "頂層宣告 #\{p0}"
    (Japanese, DTopLevel(p0)) => "最上位宣言 #\{p0}"
    (English, DExpand(p0)) => "Expand \{p0}"
    (Spanish, DExpand(p0)) => "Expandir \{p0}"
    (SimplifiedChinese, DExpand(p0)) => "展开 \{p0}"
    (TraditionalChinese, DExpand(p0)) => "展開 \{p0}"
    (Japanese, DExpand(p0)) => "\{p0} を展開"
    (English, DCollapse(p0)) => "Collapse \{p0}"
    (Spanish, DCollapse(p0)) => "Contraer \{p0}"
    (SimplifiedChinese, DCollapse(p0)) => "折叠 \{p0}"
    (TraditionalChinese, DCollapse(p0)) => "摺疊 \{p0}"
    (Japanese, DCollapse(p0)) => "\{p0} を折りたたむ"
    (English, DIgnoredChanges(p0)) =>
      "Only ignored \{p0} changed. Turn off the Ignore filter to view."
    (Spanish, DIgnoredChanges(p0)) =>
      "Solo hay cambios ignorados en \{p0}. Desactiva el filtro para verlos."
    (SimplifiedChinese, DIgnoredChanges(p0)) =>
      "仅存在已忽略的\{p0}更改，关闭对应忽略筛选即可查看。"
    (TraditionalChinese, DIgnoredChanges(p0)) =>
      "僅存在已忽略的\{p0}更改，關閉對應忽略篩選即可檢視。"
    (Japanese, DIgnoredChanges(p0)) =>
      "無視された\{p0}以外の変更はありません。無視フィルターをオフにすると表示されます。"
  }
}
