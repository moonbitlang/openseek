// Feature-owned UI messages; all supported locales are exhaustive.

///|
priv enum UiMessage {
  PreviewHtml
  ShareFile
  DownloadToLocal
  DownloadingFile
  ExcelCopyTable
  ExcelCopyTableHint
  ExcelCopyMarkdown
  ExcelCopyMarkdownHint
  ExcelCopied
  ExcelCopyFailed
  ExcelCopyTooLarge
  OfficeCitationUnavailable
  UnresolvedGithubConversations
  AddToContext
  OfficeControls
  OfficePages
  OfficeClosePages
  OfficePagesTabThumbnails
  OfficePagesTabOutline
  OfficeOutlineTabs
  OfficeOutlineList
  OfficeOutlineEmpty
  OfficePageLabel
  OfficePageCount
  OfficePageUnavailable
  OfficeFind
  OfficeZoomOut
  OfficeZoomReset
  OfficeZoomIn
  OfficePreviousSlide
  OfficeSlideNumber
  OfficeNextSlide
  OfficeSpeakerNotes
  OfficeSpeakerNotesEmpty
  OfficeBundledFonts
  OfficeInstalledFonts
  OfficeFontSource
  PdfPreviousPage
  PdfPageNumber
  PdfNextPage
  OfficeRegion
  OfficeRegionHint
  OfficeRegionFailed
  PdfCapture
  PdfCaptureHint
  PdfCaptureFailed
  PdfCaptureTooLarge
  PdfCaptureUnsupportedAnnotation
  PdfCaptureUnavailable
  PdfCaptureSubmissionFailed
  PdfCapturePendingAnnotation
  PdfEditText
  PdfEditTextLineLabel
  PdfEditUndo
  PdfEditRedo
  PdfEditLineReadOnly
  PdfEditEncrypted
  PdfEditConflict
  PdfUnsavedText
  PdfDeletedText
  PdfFitWidth
  PdfFitPage
  PdfRotate
  PdfRotateCounterClockwise
  PdfInvertColors
  PdfSearching
  PdfPreviousMatch
  PdfNextMatch
  PdfControls
  PdfUnlockTitle
  PdfPassword
  PdfPasswordLabel
  PdfIncorrectPassword
  PdfUnlock
  PdfLoading
  OfficePreviewFailed
  PdfPreviewFailed
  PdfPreviewCancelled
  OfficeSelectionFailed
  CancelSelection
  PartlyInContext
  InContext
  RemoveHunkContext
  AddRemainingChanges
  RemoveIncludedChanges
  NoCommitContent
  WaitingPlacement
  MissingCheckout
  NoConversation
  PreviewAnyway
  LoadingFile
  PickerPrompt(ExplorerMode)
  ExplorerViews
  WorkspaceFiles
  FilesLabel
  ChangedFilesHint
  ChangesLabel
  SearchWorkspace
  SearchLabel
  ResizeGraph
  GraphLabel
  RefreshGraph
  RepositoryLabel
  NoCommits
  LoadingHistory
  RetryLabel
  GitUnavailable
  EmptyBranch
  LoadingLabel
  LoadMore
  CommitHistory
  LoadingChangedFiles
  NoWorkspaceChanges
  NoFilterMatches
  SubmoduleDiff
  SymlinkDiff
  PathOutsideWorkspace
  EmptyWorkspace
  LoadingChanges
  NoChangedFiles
  NoReviewableFiles
  ChangedFiles
  ViewDiffPrefix
  OpenDiffPrefix
  MarkUnreviewed
  MarkReviewed
  ReviewedPrefix
  HideFileTree
  ShowFileTree
  WorkspaceLabel
  DiagramLabel
  SourceLabel
  RenderedLabel
  MarkdownView
  MoonModuleView
  DependencyGraph
  LineLabel
  TokenLabel
  TreeLabel
  ShowFile
  FileView
  FileLabel
  ReviewMode
  ComparisonAlgorithm
  AvailableDiff
  AvailableTokenTree
  IncludeComments
  IgnoreCommentChanges
  IgnoreComments
  CommentsIgnored
  CommentsIncluded
  IncludeTests
  IgnoreTestBlocks
  IgnoreTests
  TestsIgnored
  TestsIncluded
  PreviousChangeShortcut
  PreviousChange
  NextChangeShortcut
  NextChange
  DiffNavigation
  FileReviewed
  MarkHunkUnviewed
  MarkHunkViewed
  MarkHunkUnviewedShortcut
  MarkHunkViewedShortcut
  HunkViewed
  UnmarkHunkViewed
  MarkHunkViewedLabel
  MarkViewed
  DiffLayout
  SideBySideHint
  SplitDiffLayout
  SplitLabel
  UnifiedDiffHint
  UnifiedDiffLayout
  UnifiedLabel
  EmptyFolder
  CannotLoadFolder
  RefreshingLabel
  ReturnReviewQueue
  MarkChangedReviewed
  MarkFileUnreviewed
  MarkFileReviewed
  ViewFile
  ReturnSourcePreview
  ViewFullDiff
  FullDiffHint
  DeletedBaseline
  DeletedBaselineHint
  WorkingUnavailable
  WorkingUnavailableHint
  DiffUnavailable
  NotTextPreview
  DeletedNoBaseline
  NoBaseline
  RenderedNoGutter
  MarkdownGutterHint
  NewMarkdownHint
  DiffBaseline
  QuickDiffBaseline
  NewNoBaseline
  NewBaselineHint
  BinaryBaseline
  LargeBaseline
  BaselineFailedPrefix
  FullDiff
  FilteringCommit
  FilteringWorkingTree
  FilterFilesPath
  FilterChangedPath
  ClearFilters
  ClearLabel
  FileTypes
  NoFileTypes
  FilterExtensionPrefix
  AllFileTypes
  NoChangedTypes
  WholeFile
  LexicalFallback
  SectioningFallback
  SectionLexicalFallback
  SectionDiffFallback
  NoStructuralText
  NoTokenChanges
  NoStructuralToken
  NoDeclarationChanges
  ReorderedDeclarations
  NoSectionChanges
  InvalidSemanticResult
  WordWrap
  MarkdownSectionNumber
  PreviousSection
  NextSection
  ChangeNumber
}

///|
fn ui(locale : @i18n.Locale, message : UiMessage) -> String {
  let max_image_mib = @wire.MaxImageBytes / 1024 / 1024
  match (locale, message) {
    (English, PreviewHtml) => "Preview"
    (Spanish, PreviewHtml) => "Vista previa"
    (SimplifiedChinese, PreviewHtml) => "预览"
    (TraditionalChinese, PreviewHtml) => "預覽"
    (Japanese, PreviewHtml) => "プレビュー"
    (English, ShareFile) => "Share"
    (Spanish, ShareFile) => "Compartir"
    (SimplifiedChinese, ShareFile) => "分享"
    (TraditionalChinese, ShareFile) => "分享"
    (Japanese, ShareFile) => "共有"
    (English, DownloadToLocal) => "Download to local"
    (SimplifiedChinese, DownloadToLocal) => "下载到本地"
    (TraditionalChinese, DownloadToLocal) => "下載到本機"
    (Japanese, DownloadToLocal) => "ローカルにダウンロード"
    (Spanish, DownloadToLocal) => "Descargar al equipo"
    (English, DownloadingFile) => "Downloading…"
    (SimplifiedChinese, DownloadingFile) => "正在下载…"
    (TraditionalChinese, DownloadingFile) => "正在下載…"
    (Japanese, DownloadingFile) => "ダウンロード中…"
    (Spanish, DownloadingFile) => "Descargando…"
    (English, PickerPrompt(ExplorerFiles)) => "Select a file to open"
    (SimplifiedChinese, PickerPrompt(ExplorerFiles)) =>
      "选择要打开的文件"
    (TraditionalChinese, PickerPrompt(ExplorerFiles)) =>
      "選擇要開啟的檔案"
    (Japanese, PickerPrompt(ExplorerFiles)) => "開くファイルを選択"
    (Spanish, PickerPrompt(ExplorerFiles)) =>
      "Selecciona un archivo para abrirlo"
    (English, PickerPrompt(ExplorerChanges)) =>
      "Select a changed file to review"
    (SimplifiedChinese, PickerPrompt(ExplorerChanges)) =>
      "选择要审查的已更改文件"
    (TraditionalChinese, PickerPrompt(ExplorerChanges)) =>
      "選擇要審查的已變更檔案"
    (Japanese, PickerPrompt(ExplorerChanges)) =>
      "レビューする変更済みファイルを選択"
    (Spanish, PickerPrompt(ExplorerChanges)) =>
      "Selecciona un archivo modificado para revisarlo"
    (English, PickerPrompt(ExplorerSearch)) => "Select a search result to open"
    (SimplifiedChinese, PickerPrompt(ExplorerSearch)) =>
      "选择要打开的搜索结果"
    (TraditionalChinese, PickerPrompt(ExplorerSearch)) =>
      "選擇要開啟的搜尋結果"
    (Japanese, PickerPrompt(ExplorerSearch)) => "開く検索結果を選択"
    (Spanish, PickerPrompt(ExplorerSearch)) =>
      "Selecciona un resultado de búsqueda para abrirlo"
    (English, LoadingFile) => "Loading file…"
    (SimplifiedChinese, LoadingFile) => "正在加载文件…"
    (TraditionalChinese, LoadingFile) => "正在載入檔案…"
    (Japanese, LoadingFile) => "ファイルを読み込み中…"
    (Spanish, LoadingFile) => "Cargando archivo…"
    (English, PreviewAnyway) => "Preview anyway"
    (SimplifiedChinese, PreviewAnyway) => "仍要预览"
    (TraditionalChinese, PreviewAnyway) => "仍要預覽"
    (Japanese, PreviewAnyway) => "それでもプレビュー"
    (Spanish, PreviewAnyway) => "Previsualizar de todos modos"
    (English, ExcelCopyTable) => "Copy table"
    (SimplifiedChinese, ExcelCopyTable) => "复制表格"
    (TraditionalChinese, ExcelCopyTable) => "複製表格"
    (Japanese, ExcelCopyTable) => "表をコピー"
    (Spanish, ExcelCopyTable) => "Copiar tabla"
    (English, ExcelCopyTableHint) => "Copy selected values as a table (TSV)"
    (SimplifiedChinese, ExcelCopyTableHint) =>
      "将所选值复制为表格（TSV）"
    (TraditionalChinese, ExcelCopyTableHint) =>
      "將所選值複製為表格（TSV）"
    (Japanese, ExcelCopyTableHint) =>
      "選択した値を表としてコピー（TSV）"
    (Spanish, ExcelCopyTableHint) =>
      "Copiar los valores seleccionados como tabla (TSV)"
    (English, ExcelCopyMarkdown) => "Copy as Markdown table"
    (SimplifiedChinese, ExcelCopyMarkdown) => "复制为 Markdown 表格"
    (TraditionalChinese, ExcelCopyMarkdown) => "複製為 Markdown 表格"
    (Japanese, ExcelCopyMarkdown) => "Markdown の表としてコピー"
    (Spanish, ExcelCopyMarkdown) => "Copiar como tabla Markdown"
    (English, ExcelCopyMarkdownHint) =>
      "Copy as Markdown table; the first row becomes the header"
    (SimplifiedChinese, ExcelCopyMarkdownHint) =>
      "复制为 Markdown 表格，首行用作表头"
    (TraditionalChinese, ExcelCopyMarkdownHint) =>
      "複製為 Markdown 表格，首行用作表頭"
    (Japanese, ExcelCopyMarkdownHint) =>
      "Markdown の表としてコピー（先頭行は見出し）"
    (Spanish, ExcelCopyMarkdownHint) =>
      "Copiar como tabla Markdown; la primera fila será el encabezado"
    (English, ExcelCopied) => "Copied"
    (SimplifiedChinese, ExcelCopied) => "已复制"
    (TraditionalChinese, ExcelCopied) => "已複製"
    (Japanese, ExcelCopied) => "コピーしました"
    (Spanish, ExcelCopied) => "Copiado"
    (English, ExcelCopyFailed) => "Copy failed. Try again."
    (SimplifiedChinese, ExcelCopyFailed) => "复制失败，请重试。"
    (TraditionalChinese, ExcelCopyFailed) => "複製失敗，請重試。"
    (Japanese, ExcelCopyFailed) =>
      "コピーに失敗しました。再試行してください。"
    (Spanish, ExcelCopyFailed) => "No se pudo copiar. Inténtalo de nuevo."
    (English, ExcelCopyTooLarge) => "Select at most 1,000,000 cells to copy."
    (SimplifiedChinese, ExcelCopyTooLarge) =>
      "选区超过 100 万个单元格，请缩小后复制。"
    (TraditionalChinese, ExcelCopyTooLarge) =>
      "選取範圍超過 100 萬個儲存格，請縮小後複製。"
    (Japanese, ExcelCopyTooLarge) =>
      "選択範囲を100万セル以下にしてコピーしてください。"
    (Spanish, ExcelCopyTooLarge) =>
      "Selecciona como máximo 1.000.000 de celdas para copiar."
    (English, OfficePages) => "Page thumbnails"
    (SimplifiedChinese, OfficePages) => "页面缩略图"
    (TraditionalChinese, OfficePages) => "頁面縮圖"
    (Japanese, OfficePages) => "ページのサムネイル"
    (Spanish, OfficePages) => "Miniaturas de páginas"
    (English, OfficeClosePages) => "Hide page thumbnails"
    (SimplifiedChinese, OfficeClosePages) => "收起页面缩略图"
    (TraditionalChinese, OfficeClosePages) => "收合頁面縮圖"
    (Japanese, OfficeClosePages) => "サムネイルを閉じる"
    (Spanish, OfficeClosePages) => "Ocultar miniaturas"
    (English, OfficePageLabel) => "Page {page}"
    (SimplifiedChinese, OfficePageLabel) => "第 {page} 页"
    (TraditionalChinese, OfficePageLabel) => "第 {page} 頁"
    (Japanese, OfficePageLabel) => "{page} ページ"
    (Spanish, OfficePageLabel) => "Página {page}"
    (English, OfficePageCount) => "Pages · {count}"
    (SimplifiedChinese, OfficePageCount) => "{count} 页"
    (TraditionalChinese, OfficePageCount) => "{count} 頁"
    (Japanese, OfficePageCount) => "{count} ページ"
    (Spanish, OfficePageCount) => "Páginas · {count}"
    (English, OfficePageUnavailable) => "Preview unavailable"
    (SimplifiedChinese, OfficePageUnavailable) => "预览不可用"
    (TraditionalChinese, OfficePageUnavailable) => "預覽無法使用"
    (Japanese, OfficePageUnavailable) =>
      "プレビューを表示できません"
    (Spanish, OfficePageUnavailable) => "Vista previa no disponible"
    (English, OfficePagesTabThumbnails) => "Pages"
    (SimplifiedChinese, OfficePagesTabThumbnails) => "页面"
    (TraditionalChinese, OfficePagesTabThumbnails) => "頁面"
    (Japanese, OfficePagesTabThumbnails) => "ページ"
    (Spanish, OfficePagesTabThumbnails) => "Páginas"
    (English, OfficePagesTabOutline) => "Outline"
    (SimplifiedChinese, OfficePagesTabOutline) => "目录"
    (TraditionalChinese, OfficePagesTabOutline) => "目錄"
    (Japanese, OfficePagesTabOutline) => "アウトライン"
    (Spanish, OfficePagesTabOutline) => "Esquema"
    (English, OfficeOutlineTabs) => "Document navigation views"
    (SimplifiedChinese, OfficeOutlineTabs) => "文档导航视图"
    (TraditionalChinese, OfficeOutlineTabs) => "文件導覽檢視"
    (Japanese, OfficeOutlineTabs) => "文書ナビゲーション表示"
    (Spanish, OfficeOutlineTabs) => "Vistas de navegación del documento"
    (English, OfficeOutlineList) => "Document outline"
    (SimplifiedChinese, OfficeOutlineList) => "文档目录"
    (TraditionalChinese, OfficeOutlineList) => "文件目錄"
    (Japanese, OfficeOutlineList) => "文書アウトライン"
    (Spanish, OfficeOutlineList) => "Esquema del documento"
    (English, OfficeOutlineEmpty) => "No outline available"
    (SimplifiedChinese, OfficeOutlineEmpty) => "暂无目录"
    (TraditionalChinese, OfficeOutlineEmpty) => "尚無目錄"
    (Japanese, OfficeOutlineEmpty) => "アウトラインはありません"
    (Spanish, OfficeOutlineEmpty) => "Sin esquema disponible"
    (English, OfficeControls) => "Office viewer controls"
    (SimplifiedChinese, OfficeControls) => "文档预览控件"
    (TraditionalChinese, OfficeControls) => "文件預覽控制項"
    (Japanese, OfficeControls) => "文書プレビューの操作"
    (Spanish, OfficeControls) => "Controles de vista del documento"
    (English, OfficeFind) => "Find in document"
    (SimplifiedChinese, OfficeFind) => "在文档中查找"
    (TraditionalChinese, OfficeFind) => "在文件中尋找"
    (Japanese, OfficeFind) => "文書内を検索"
    (Spanish, OfficeFind) => "Buscar en el documento"
    (English, OfficeZoomOut) => "Zoom out"
    (SimplifiedChinese, OfficeZoomOut) => "缩小"
    (TraditionalChinese, OfficeZoomOut) => "縮小"
    (Japanese, OfficeZoomOut) => "縮小"
    (Spanish, OfficeZoomOut) => "Alejar"
    (English, OfficeZoomReset) => "Reset zoom to 100%"
    (SimplifiedChinese, OfficeZoomReset) => "重置缩放为 100%"
    (TraditionalChinese, OfficeZoomReset) => "重設縮放為 100%"
    (Japanese, OfficeZoomReset) => "ズームを 100% にリセット"
    (Spanish, OfficeZoomReset) => "Restablecer el zoom al 100%"
    (English, OfficeZoomIn) => "Zoom in"
    (SimplifiedChinese, OfficeZoomIn) => "放大"
    (TraditionalChinese, OfficeZoomIn) => "放大"
    (Japanese, OfficeZoomIn) => "拡大"
    (Spanish, OfficeZoomIn) => "Acercar"
    (English, OfficePreviousSlide) => "Previous slide"
    (SimplifiedChinese, OfficePreviousSlide) => "上一张幻灯片"
    (TraditionalChinese, OfficePreviousSlide) => "上一張投影片"
    (Japanese, OfficePreviousSlide) => "前のスライド"
    (Spanish, OfficePreviousSlide) => "Diapositiva anterior"
    (English, OfficeSlideNumber) => "Slide number"
    (SimplifiedChinese, OfficeSlideNumber) => "幻灯片页码"
    (TraditionalChinese, OfficeSlideNumber) => "投影片頁碼"
    (Japanese, OfficeSlideNumber) => "スライド番号"
    (Spanish, OfficeSlideNumber) => "Número de diapositiva"
    (English, OfficeNextSlide) => "Next slide"
    (SimplifiedChinese, OfficeNextSlide) => "下一张幻灯片"
    (TraditionalChinese, OfficeNextSlide) => "下一張投影片"
    (Japanese, OfficeNextSlide) => "次のスライド"
    (Spanish, OfficeNextSlide) => "Diapositiva siguiente"
    (English, OfficeSpeakerNotes) => "Speaker notes"
    (SimplifiedChinese, OfficeSpeakerNotes) => "演讲者备注"
    (TraditionalChinese, OfficeSpeakerNotes) => "演講者備註"
    (Japanese, OfficeSpeakerNotes) => "発表者ノート"
    (Spanish, OfficeSpeakerNotes) => "Notas del orador"
    (English, OfficeSpeakerNotesEmpty) => "No speaker notes for this slide"
    (SimplifiedChinese, OfficeSpeakerNotesEmpty) => "当前幻灯片无备注"
    (TraditionalChinese, OfficeSpeakerNotesEmpty) => "目前投影片無備註"
    (Japanese, OfficeSpeakerNotesEmpty) =>
      "このスライドにはノートがありません"
    (Spanish, OfficeSpeakerNotesEmpty) => "No hay notas para esta diapositiva"
    (English, OfficeBundledFonts) => "Use bundled Office fonts"
    (SimplifiedChinese, OfficeBundledFonts) => "使用随应用提供的字体"
    (TraditionalChinese, OfficeBundledFonts) =>
      "使用應用程式提供的字型"
    (Japanese, OfficeBundledFonts) => "アプリ付属のフォントを使用"
    (Spanish, OfficeBundledFonts) => "Usar las fuentes incluidas"
    (English, OfficeInstalledFonts) => "Prefer installed Office fonts"
    (SimplifiedChinese, OfficeInstalledFonts) => "优先使用本机字体"
    (TraditionalChinese, OfficeInstalledFonts) => "優先使用本機字型"
    (Japanese, OfficeInstalledFonts) =>
      "インストール済みのフォントを優先"
    (Spanish, OfficeInstalledFonts) => "Preferir las fuentes instaladas"
    (English, OfficeFontSource) => "Document fonts"
    (SimplifiedChinese, OfficeFontSource) => "文档字体"
    (TraditionalChinese, OfficeFontSource) => "文件字型"
    (Japanese, OfficeFontSource) => "文書のフォント"
    (Spanish, OfficeFontSource) => "Fuentes del documento"
    (English, PdfPreviousPage) => "Previous page"
    (SimplifiedChinese, PdfPreviousPage) => "上一页"
    (TraditionalChinese, PdfPreviousPage) => "上一頁"
    (Japanese, PdfPreviousPage) => "前のページ"
    (Spanish, PdfPreviousPage) => "Página anterior"
    (English, PdfPageNumber) => "PDF page number"
    (SimplifiedChinese, PdfPageNumber) => "PDF 页码"
    (TraditionalChinese, PdfPageNumber) => "PDF 頁碼"
    (Japanese, PdfPageNumber) => "PDF のページ番号"
    (Spanish, PdfPageNumber) => "Número de página del PDF"
    (English, PdfNextPage) => "Next page"
    (SimplifiedChinese, PdfNextPage) => "下一页"
    (TraditionalChinese, PdfNextPage) => "下一頁"
    (Japanese, PdfNextPage) => "次のページ"
    (Spanish, PdfNextPage) => "Página siguiente"
    (English, OfficeRegion) => "Annotate region"
    (SimplifiedChinese, OfficeRegion) => "区域批注"
    (TraditionalChinese, OfficeRegion) => "區域批註"
    (Japanese, OfficeRegion) => "範囲にコメント"
    (Spanish, OfficeRegion) => "Anotar región"
    (English, OfficeRegionHint) =>
      "Click an element or drag a region to comment · Esc to cancel"
    (SimplifiedChinese, OfficeRegionHint) =>
      "点击内容或拖选区域添加批注 · Esc 取消"
    (TraditionalChinese, OfficeRegionHint) =>
      "點擊內容或拖選區域新增批註 · Esc 取消"
    (Japanese, OfficeRegionHint) =>
      "要素をクリック、または範囲をドラッグしてコメント · Esc でキャンセル"
    (Spanish, OfficeRegionHint) =>
      "Haz clic o arrastra una región para comentar · Esc para cancelar"
    (English, OfficeRegionFailed) =>
      "Could not capture this region. Try selecting it again."
    (SimplifiedChinese, OfficeRegionFailed) =>
      "未能截取该区域，请重新选择。"
    (TraditionalChinese, OfficeRegionFailed) =>
      "未能擷取該區域，請重新選取。"
    (Japanese, OfficeRegionFailed) =>
      "この範囲を撮影できませんでした。もう一度選択してください。"
    (Spanish, OfficeRegionFailed) =>
      "No se pudo capturar la región. Selecciónala de nuevo."
    (English, PdfCapture) => "Capture region"
    (SimplifiedChinese, PdfCapture) => "区域截图"
    (TraditionalChinese, PdfCapture) => "區域截圖"
    (Japanese, PdfCapture) => "範囲を撮影"
    (Spanish, PdfCapture) => "Capturar región"
    (English, PdfCaptureHint) =>
      "Click text or drag a region to annotate · Esc to cancel"
    (English, PdfCapturePendingAnnotation) =>
      "Submit or cancel the current annotation before capturing a region."
    (SimplifiedChinese, PdfCapturePendingAnnotation) =>
      "请先提交或取消当前批注，再进行区域截图。"
    (TraditionalChinese, PdfCapturePendingAnnotation) =>
      "請先提交或取消目前的註解，再擷取區域。"
    (Japanese, PdfCapturePendingAnnotation) =>
      "範囲を撮影する前に、現在の注釈を送信またはキャンセルしてください。"
    (Spanish, PdfCapturePendingAnnotation) =>
      "Envía o cancela la anotación actual antes de capturar una región."
    (SimplifiedChinese, PdfCaptureHint) =>
      "点击文字或拖动框选以批注 · Esc 取消"
    (TraditionalChinese, PdfCaptureHint) =>
      "點擊文字或拖曳框選以註解 · Esc 取消"
    (Japanese, PdfCaptureHint) =>
      "文字をクリック、または範囲をドラッグして注釈 · Esc でキャンセル"
    (Spanish, PdfCaptureHint) =>
      "Haz clic en texto o arrastra una región para anotar · Esc para cancelar"
    (English, PdfCaptureFailed) =>
      "Capture failed. Wait for the PDF to finish rendering and retry."
    (SimplifiedChinese, PdfCaptureFailed) =>
      "截图失败，请等待 PDF 渲染完成后重试。"
    (TraditionalChinese, PdfCaptureFailed) =>
      "截圖失敗，請等待 PDF 繪製完成後重試。"
    (Japanese, PdfCaptureFailed) =>
      "撮影に失敗しました。PDF の描画完了後に再試行してください。"
    (Spanish, PdfCaptureFailed) =>
      "Error al capturar. Espera a que cargue el PDF y reintenta."
    (English, PdfCaptureTooLarge) =>
      "Screenshot too large (max \{max_image_mib} MiB). Select a smaller region."
    (English, PdfCaptureUnsupportedAnnotation) =>
      "Can't capture this form or annotation. Pick another region."
    (SimplifiedChinese, PdfCaptureUnsupportedAnnotation) =>
      "无法截取此表单或批注，请换个区域。"
    (TraditionalChinese, PdfCaptureUnsupportedAnnotation) =>
      "無法擷取此表單或註解，請換個區域。"
    (Japanese, PdfCaptureUnsupportedAnnotation) =>
      "このフォーム・注釈は撮影できません。別の範囲を選んでください。"
    (Spanish, PdfCaptureUnsupportedAnnotation) =>
      "No se puede capturar este formulario o anotación. Elige otra región."
    (SimplifiedChinese, PdfCaptureTooLarge) =>
      "截图过大（最大 \{max_image_mib} MiB），请缩小选区。"
    (TraditionalChinese, PdfCaptureTooLarge) =>
      "截圖過大（最大 \{max_image_mib} MiB），請縮小選區。"
    (Japanese, PdfCaptureTooLarge) =>
      "画像が大きすぎます（最大 \{max_image_mib} MiB）。範囲を小さくしてください。"
    (Spanish, PdfCaptureTooLarge) =>
      "Captura demasiado grande (máx. \{max_image_mib} MiB). Elige una región más pequeña."
    (English, PdfCaptureUnavailable) =>
      "Open a chat with an image-capable model to attach screenshots."
    (SimplifiedChinese, PdfCaptureUnavailable) =>
      "请切换到支持图片的模型对话以添加截图。"
    (TraditionalChinese, PdfCaptureUnavailable) =>
      "請切換到支援圖片的模型對話以加入截圖。"
    (Japanese, PdfCaptureUnavailable) =>
      "画像を添付するには画像対応モデルの会話を開いてください。"
    (Spanish, PdfCaptureUnavailable) =>
      "Abre un chat con un modelo que admita imágenes para adjuntar capturas."
    (English, PdfCaptureSubmissionFailed) =>
      "Couldn't attach screenshot. Use an image-capable model in normal chat."
    (SimplifiedChinese, PdfCaptureSubmissionFailed) =>
      "无法添加截图，请在普通对话中使用支持图片的模型。"
    (TraditionalChinese, PdfCaptureSubmissionFailed) =>
      "無法加入截圖，請在一般對話中使用支援圖片的模型。"
    (Japanese, PdfCaptureSubmissionFailed) =>
      "スクリーンショットを追加できません。通常チャットで画像対応モデルを使用してください。"
    (Spanish, PdfCaptureSubmissionFailed) =>
      "No se pudo adjuntar la captura. Usa un modelo con imágenes en un chat normal."
    (English, PdfFitWidth) => "Fit page width"
    (SimplifiedChinese, PdfFitWidth) => "适应页宽"
    (TraditionalChinese, PdfFitWidth) => "符合頁面寬度"
    (Japanese, PdfFitWidth) => "ページ幅に合わせる"
    (Spanish, PdfFitWidth) => "Ajustar al ancho de página"
    (English, PdfFitPage) => "Fit whole page"
    (SimplifiedChinese, PdfFitPage) => "适应整页"
    (TraditionalChinese, PdfFitPage) => "符合整頁"
    (Japanese, PdfFitPage) => "ページ全体を表示"
    (Spanish, PdfFitPage) => "Ajustar página completa"
    (English, PdfRotate) => "Rotate clockwise"
    (SimplifiedChinese, PdfRotate) => "顺时针旋转"
    (TraditionalChinese, PdfRotate) => "順時針旋轉"
    (Japanese, PdfRotate) => "時計回りに回転"
    (Spanish, PdfRotate) => "Girar en sentido horario"
    (English, PdfRotateCounterClockwise) => "Rotate counter-clockwise"
    (SimplifiedChinese, PdfRotateCounterClockwise) => "逆时针旋转"
    (TraditionalChinese, PdfRotateCounterClockwise) => "逆時針旋轉"
    (Japanese, PdfRotateCounterClockwise) => "反時計回りに回転"
    (Spanish, PdfRotateCounterClockwise) => "Girar en sentido antihorario"
    (English, PdfInvertColors) => "Invert page colors for dark reading"
    (SimplifiedChinese, PdfInvertColors) => "深色护眼反色"
    (TraditionalChinese, PdfInvertColors) => "深色護眼反色"
    (Japanese, PdfInvertColors) => "ページの色を反転"
    (Spanish, PdfInvertColors) => "Invertir colores de página"
    (English, PdfSearching) => "Searching…"
    (SimplifiedChinese, PdfSearching) => "正在查找…"
    (TraditionalChinese, PdfSearching) => "正在尋找…"
    (Japanese, PdfSearching) => "検索中…"
    (Spanish, PdfSearching) => "Buscando…"
    (English, PdfPreviousMatch) => "Previous match"
    (SimplifiedChinese, PdfPreviousMatch) => "上一个匹配项"
    (TraditionalChinese, PdfPreviousMatch) => "上一個符合項目"
    (Japanese, PdfPreviousMatch) => "前の一致"
    (Spanish, PdfPreviousMatch) => "Coincidencia anterior"
    (English, PdfNextMatch) => "Next match"
    (SimplifiedChinese, PdfNextMatch) => "下一个匹配项"
    (TraditionalChinese, PdfNextMatch) => "下一個符合項目"
    (Japanese, PdfNextMatch) => "次の一致"
    (Spanish, PdfNextMatch) => "Coincidencia siguiente"
    (English, PdfControls) => "PDF viewer controls"
    (SimplifiedChinese, PdfControls) => "PDF 预览控件"
    (TraditionalChinese, PdfControls) => "PDF 預覽控制項"
    (Japanese, PdfControls) => "PDF プレビューの操作"
    (Spanish, PdfControls) => "Controles de vista del PDF"
    (English, PdfEditText) => "Edit text"
    (SimplifiedChinese, PdfEditText) => "编辑文字"
    (TraditionalChinese, PdfEditText) => "編輯文字"
    (Japanese, PdfEditText) => "テキストを編集"
    (Spanish, PdfEditText) => "Editar texto"
    (English, PdfEditTextLineLabel) => "Edit PDF text line"
    (SimplifiedChinese, PdfEditTextLineLabel) => "编辑 PDF 文本行"
    (TraditionalChinese, PdfEditTextLineLabel) => "編輯 PDF 文字行"
    (Japanese, PdfEditTextLineLabel) => "PDF テキスト行を編集"
    (Spanish, PdfEditTextLineLabel) => "Editar línea de texto del PDF"
    (English, PdfEditUndo) => "Undo PDF text edit"
    (SimplifiedChinese, PdfEditUndo) => "撤销 PDF 修改"
    (TraditionalChinese, PdfEditUndo) => "復原 PDF 修改"
    (Japanese, PdfEditUndo) => "PDF の編集を元に戻す"
    (Spanish, PdfEditUndo) => "Deshacer edición del PDF"
    (English, PdfEditRedo) => "Redo PDF text edit"
    (SimplifiedChinese, PdfEditRedo) => "重做 PDF 修改"
    (TraditionalChinese, PdfEditRedo) => "重做 PDF 修改"
    (Japanese, PdfEditRedo) => "PDF の編集をやり直す"
    (Spanish, PdfEditRedo) => "Rehacer edición del PDF"
    (English, PdfEditLineReadOnly) =>
      "This text line cannot be edited in place."
    (SimplifiedChinese, PdfEditLineReadOnly) =>
      "此文本行不支持原地编辑。"
    (TraditionalChinese, PdfEditLineReadOnly) =>
      "此文字行不支援原地編輯。"
    (Japanese, PdfEditLineReadOnly) =>
      "このテキスト行はその場で編集できません。"
    (Spanish, PdfEditLineReadOnly) =>
      "Esta línea de texto no se puede editar en el lugar."
    (English, PdfEditEncrypted) => "Encrypted PDFs cannot be edited in place."
    (SimplifiedChinese, PdfEditEncrypted) =>
      "加密的 PDF 不支持原地编辑文字。"
    (TraditionalChinese, PdfEditEncrypted) =>
      "加密的 PDF 不支援原地編輯文字。"
    (Japanese, PdfEditEncrypted) =>
      "暗号化された PDF はその場で編集できません。"
    (Spanish, PdfEditEncrypted) =>
      "Los PDF cifrados no se pueden editar en el lugar."
    (English, PdfUnsavedText) => "Unsaved PDF text"
    (English, PdfDeletedText) => "(deleted)"
    (SimplifiedChinese, PdfUnsavedText) => "未保存的 PDF 文本"
    (SimplifiedChinese, PdfDeletedText) => "（删除）"
    (TraditionalChinese, PdfUnsavedText) => "未儲存的 PDF 文字"
    (TraditionalChinese, PdfDeletedText) => "（刪除）"
    (Japanese, PdfUnsavedText) => "未保存の PDF テキスト"
    (Japanese, PdfDeletedText) => "（削除）"
    (Spanish, PdfUnsavedText) => "Texto del PDF sin guardar"
    (Spanish, PdfDeletedText) => "(eliminado)"
    (English, PdfEditConflict) =>
      "The PDF changed on disk while editing. Reload and try again."
    (SimplifiedChinese, PdfEditConflict) =>
      "编辑期间 PDF 在磁盘上已被修改，请重新加载后重试。"
    (TraditionalChinese, PdfEditConflict) =>
      "編輯期間 PDF 在磁碟上已被修改，請重新載入後重試。"
    (Japanese, PdfEditConflict) =>
      "編集中にディスク上の PDF が変更されました。再読み込みしてやり直してください。"
    (Spanish, PdfEditConflict) =>
      "El PDF cambió en el disco durante la edición. Vuelve a cargarlo e inténtalo de nuevo."
    (English, PdfUnlockTitle) => "Unlock PDF"
    (SimplifiedChinese, PdfUnlockTitle) => "解锁 PDF"
    (TraditionalChinese, PdfUnlockTitle) => "解鎖 PDF"
    (Japanese, PdfUnlockTitle) => "PDF のロックを解除"
    (Spanish, PdfUnlockTitle) => "Desbloquear PDF"
    (English, PdfPassword) => "Password"
    (SimplifiedChinese, PdfPassword) => "密码"
    (TraditionalChinese, PdfPassword) => "密碼"
    (Japanese, PdfPassword) => "パスワード"
    (Spanish, PdfPassword) => "Contraseña"
    (English, PdfPasswordLabel) => "PDF password"
    (SimplifiedChinese, PdfPasswordLabel) => "PDF 密码"
    (TraditionalChinese, PdfPasswordLabel) => "PDF 密碼"
    (Japanese, PdfPasswordLabel) => "PDF のパスワード"
    (Spanish, PdfPasswordLabel) => "Contraseña del PDF"
    (English, PdfIncorrectPassword) => "Incorrect password."
    (SimplifiedChinese, PdfIncorrectPassword) => "密码错误。"
    (TraditionalChinese, PdfIncorrectPassword) => "密碼錯誤。"
    (Japanese, PdfIncorrectPassword) =>
      "パスワードが正しくありません。"
    (Spanish, PdfIncorrectPassword) => "Contraseña incorrecta."
    (English, PdfUnlock) => "Unlock"
    (SimplifiedChinese, PdfUnlock) => "解锁"
    (TraditionalChinese, PdfUnlock) => "解鎖"
    (Japanese, PdfUnlock) => "ロックを解除"
    (Spanish, PdfUnlock) => "Desbloquear"
    (English, PdfLoading) => "Loading PDF…"
    (SimplifiedChinese, PdfLoading) => "正在加载 PDF…"
    (TraditionalChinese, PdfLoading) => "正在載入 PDF…"
    (Japanese, PdfLoading) => "PDF を読み込み中…"
    (Spanish, PdfLoading) => "Cargando PDF…"
    (English, OfficePreviewFailed) =>
      "Could not preview this document. Try reopening the file."
    (SimplifiedChinese, OfficePreviewFailed) =>
      "无法预览此文档。请重新打开文件。"
    (TraditionalChinese, OfficePreviewFailed) =>
      "無法預覽此文件。請重新開啟檔案。"
    (Japanese, OfficePreviewFailed) =>
      "この文書をプレビューできませんでした。ファイルを開き直してください。"
    (Spanish, OfficePreviewFailed) =>
      "No se pudo previsualizar este documento. Vuelve a abrir el archivo."
    (English, PdfPreviewFailed) =>
      "Could not preview this PDF. Try reopening the file."
    (SimplifiedChinese, PdfPreviewFailed) =>
      "无法预览此 PDF。请重新打开文件。"
    (TraditionalChinese, PdfPreviewFailed) =>
      "無法預覽此 PDF。請重新開啟檔案。"
    (Japanese, PdfPreviewFailed) =>
      "この PDF をプレビューできませんでした。ファイルを開き直してください。"
    (Spanish, PdfPreviewFailed) =>
      "No se pudo previsualizar este PDF. Vuelve a abrir el archivo."
    (English, PdfPreviewCancelled) =>
      "PDF preview cancelled. Reopen the file to try again."
    (SimplifiedChinese, PdfPreviewCancelled) =>
      "已取消 PDF 预览。重新打开文件即可重试。"
    (TraditionalChinese, PdfPreviewCancelled) =>
      "已取消 PDF 預覽。重新開啟檔案即可重試。"
    (Japanese, PdfPreviewCancelled) =>
      "PDF のプレビューをキャンセルしました。ファイルを開き直すと再試行できます。"
    (Spanish, PdfPreviewCancelled) =>
      "Vista del PDF cancelada. Vuelve a abrir el archivo para intentarlo de nuevo."
    (English, OfficeCitationUnavailable) =>
      "Citation not found in preview. Check page, heading, or cells in the file."
    (SimplifiedChinese, OfficeCitationUnavailable) =>
      "预览中未找到引用，请核对页码、标题或单元格。"
    (TraditionalChinese, OfficeCitationUnavailable) =>
      "預覽中找不到引用，請核對頁碼、標題或儲存格。"
    (Japanese, OfficeCitationUnavailable) =>
      "引用位置が見つかりません。ページ・見出し・セル範囲をご確認ください。"
    (Spanish, OfficeCitationUnavailable) =>
      "Cita no encontrada. Revisa la página, título o celdas en el archivo."
    (English, OfficeSelectionFailed) =>
      "Could not add this selection. Select the content again."
    (SimplifiedChinese, OfficeSelectionFailed) =>
      "无法添加所选内容。请重新选择。"
    (TraditionalChinese, OfficeSelectionFailed) =>
      "無法新增所選內容。請重新選取。"
    (Japanese, OfficeSelectionFailed) =>
      "選択した内容を追加できませんでした。もう一度選択してください。"
    (Spanish, OfficeSelectionFailed) =>
      "No se pudo añadir esta selección. Vuelve a seleccionar el contenido."
    (English, UnresolvedGithubConversations) =>
      "Unresolved GitHub conversations"
    (SimplifiedChinese, UnresolvedGithubConversations) =>
      "未解决的 GitHub 讨论"
    (TraditionalChinese, UnresolvedGithubConversations) =>
      "未解決的 GitHub 討論"
    (Japanese, UnresolvedGithubConversations) =>
      "未解決の GitHub ディスカッション"
    (Spanish, UnresolvedGithubConversations) =>
      "Discusiones de GitHub sin resolver"
    (English, AddToContext) => "Add to context"
    (Spanish, AddToContext) => "Añadir al contexto"
    (SimplifiedChinese, AddToContext) => "添加到上下文"
    (TraditionalChinese, AddToContext) => "新增到上下文"
    (Japanese, AddToContext) => "コンテキストに追加"
    (English, CancelSelection) => "Cancel"
    (Spanish, CancelSelection) => "Cancelar"
    (SimplifiedChinese, CancelSelection) => "取消"
    (TraditionalChinese, CancelSelection) => "取消"
    (Japanese, CancelSelection) => "キャンセル"
    (English, PartlyInContext) => "Partly in context"
    (Spanish, PartlyInContext) => "Parcialmente en el contexto"
    (SimplifiedChinese, PartlyInContext) => "部分已在上下文中"
    (TraditionalChinese, PartlyInContext) => "部分已在上下文中"
    (Japanese, PartlyInContext) =>
      "一部がコンテキストに含まれています"
    (English, InContext) => "In context"
    (Spanish, InContext) => "En el contexto"
    (SimplifiedChinese, InContext) => "已在上下文中"
    (TraditionalChinese, InContext) => "已在上下文中"
    (Japanese, InContext) => "コンテキストに含まれています"
    (English, RemoveHunkContext) => "Remove this hunk from context"
    (Spanish, RemoveHunkContext) => "Quitar este bloque del contexto"
    (SimplifiedChinese, RemoveHunkContext) => "从上下文移除此差异块"
    (TraditionalChinese, RemoveHunkContext) => "從上下文移除此差異塊"
    (Japanese, RemoveHunkContext) =>
      "この差分ブロックをコンテキストから削除"
    (English, AddRemainingChanges) => "Add remaining changes"
    (Spanish, AddRemainingChanges) => "Añadir cambios restantes"
    (SimplifiedChinese, AddRemainingChanges) => "添加其余更改"
    (TraditionalChinese, AddRemainingChanges) => "新增其餘更改"
    (Japanese, AddRemainingChanges) => "残りの変更を追加"
    (English, RemoveIncludedChanges) => "Remove included changes"
    (Spanish, RemoveIncludedChanges) => "Quitar cambios incluidos"
    (SimplifiedChinese, RemoveIncludedChanges) => "移除已包含的更改"
    (TraditionalChinese, RemoveIncludedChanges) => "移除已包含的更改"
    (Japanese, RemoveIncludedChanges) => "含まれている変更を削除"
    (English, NoCommitContent) =>
      "No file content exists on either side of this commit."
    (Spanish, NoCommitContent) =>
      "No existe contenido del archivo en ninguno de los lados de este commit."
    (SimplifiedChinese, NoCommitContent) =>
      "此提交的两侧均无文件内容。"
    (TraditionalChinese, NoCommitContent) =>
      "此提交的兩側均無檔案內容。"
    (Japanese, NoCommitContent) =>
      "このコミットの両側にファイルの内容がありません。"
    (English, WaitingPlacement) => "Waiting for workspace placement…"
    (Spanish, WaitingPlacement) =>
      "Esperando la ubicación del espacio de trabajo…"
    (SimplifiedChinese, WaitingPlacement) => "正在等待工作区就绪…"
    (TraditionalChinese, WaitingPlacement) => "正在等待工作區就緒…"
    (Japanese, WaitingPlacement) =>
      "ワークスペースの準備を待機中…"
    (English, MissingCheckout) => "Worktree checkout is missing."
    (Spanish, MissingCheckout) => "Falta la copia de trabajo del worktree."
    (SimplifiedChinese, MissingCheckout) => "工作树检出目录缺失。"
    (TraditionalChinese, MissingCheckout) => "工作樹檢出目錄缺失。"
    (Japanese, MissingCheckout) =>
      "ワークツリーのチェックアウトがありません。"
    (English, NoConversation) => "No conversation selected."
    (Spanish, NoConversation) => "No hay ninguna conversación seleccionada."
    (SimplifiedChinese, NoConversation) => "未选择对话。"
    (TraditionalChinese, NoConversation) => "未選擇對話。"
    (Japanese, NoConversation) =>
      "チャットが選択されていません。"
    (English, ExplorerViews) => "Explorer views"
    (Spanish, ExplorerViews) => "Vistas del explorador"
    (SimplifiedChinese, ExplorerViews) => "资源管理器视图"
    (TraditionalChinese, ExplorerViews) => "資源管理器檢視"
    (Japanese, ExplorerViews) => "エクスプローラービュー"
    (English, WorkspaceFiles) => "Workspace files"
    (Spanish, WorkspaceFiles) => "Archivos del espacio de trabajo"
    (SimplifiedChinese, WorkspaceFiles) => "工作区文件"
    (TraditionalChinese, WorkspaceFiles) => "工作區檔案"
    (Japanese, WorkspaceFiles) => "ワークスペースのファイル"
    (English, FilesLabel) => "Files"
    (Spanish, FilesLabel) => "Archivos"
    (SimplifiedChinese, FilesLabel) => "文件"
    (TraditionalChinese, FilesLabel) => "檔案"
    (Japanese, FilesLabel) => "ファイル"
    (English, ChangedFilesHint) => "Changed files (click again to refresh)"
    (Spanish, ChangedFilesHint) =>
      "Archivos modificados (haz clic de nuevo para actualizar)"
    (SimplifiedChinese, ChangedFilesHint) =>
      "更改的文件（再次点击刷新）"
    (TraditionalChinese, ChangedFilesHint) =>
      "更改的檔案（再次點選重新整理）"
    (Japanese, ChangedFilesHint) =>
      "変更したファイル（再クリックで更新）"
    (English, ChangesLabel) => "Changes"
    (Spanish, ChangesLabel) => "Cambios"
    (SimplifiedChinese, ChangesLabel) => "更改"
    (TraditionalChinese, ChangesLabel) => "更改"
    (Japanese, ChangesLabel) => "変更"
    (English, SearchWorkspace) => "Search across the workspace"
    (Spanish, SearchWorkspace) => "Buscar en el espacio de trabajo"
    (SimplifiedChinese, SearchWorkspace) => "搜索整个工作区"
    (TraditionalChinese, SearchWorkspace) => "搜尋整個工作區"
    (Japanese, SearchWorkspace) => "ワークスペース全体を検索"
    (English, SearchLabel) => "Search"
    (Spanish, SearchLabel) => "Buscar"
    (SimplifiedChinese, SearchLabel) => "搜索"
    (TraditionalChinese, SearchLabel) => "搜尋"
    (Japanese, SearchLabel) => "検索"
    (English, ResizeGraph) => "Resize Changes and Git Graph"
    (Spanish, ResizeGraph) => "Ajustar tamaño de Cambios y Grafo de Git"
    (SimplifiedChinese, ResizeGraph) => "调整更改列表和 Git 图的大小"
    (TraditionalChinese, ResizeGraph) =>
      "調整更改列表和 Git 圖的大小"
    (Japanese, ResizeGraph) =>
      "変更一覧と Git グラフのサイズを変更"
    (English, GraphLabel) => "Graph"
    (Spanish, GraphLabel) => "Grafo"
    (SimplifiedChinese, GraphLabel) => "提交图"
    (TraditionalChinese, GraphLabel) => "提交圖"
    (Japanese, GraphLabel) => "コミットグラフ"
    (English, RefreshGraph) => "Refresh Git Graph"
    (Spanish, RefreshGraph) => "Actualizar grafo de Git"
    (SimplifiedChinese, RefreshGraph) => "刷新 Git 图"
    (TraditionalChinese, RefreshGraph) => "重新整理 Git 圖"
    (Japanese, RefreshGraph) => "Git グラフを更新"
    (English, RepositoryLabel) => "Repository"
    (Spanish, RepositoryLabel) => "Repositorio"
    (SimplifiedChinese, RepositoryLabel) => "仓库"
    (TraditionalChinese, RepositoryLabel) => "倉庫"
    (Japanese, RepositoryLabel) => "リポジトリ"
    (English, NoCommits) => "No commits"
    (Spanish, NoCommits) => "No hay commits"
    (SimplifiedChinese, NoCommits) => "没有提交"
    (TraditionalChinese, NoCommits) => "沒有提交"
    (Japanese, NoCommits) => "コミットなし"
    (English, LoadingHistory) => "Loading Git history…"
    (Spanish, LoadingHistory) => "Cargando historial de Git…"
    (SimplifiedChinese, LoadingHistory) => "正在加载 Git 历史…"
    (TraditionalChinese, LoadingHistory) => "正在載入 Git 歷史…"
    (Japanese, LoadingHistory) => "Git 履歴を読み込み中…"
    (English, RetryLabel) => "Retry"
    (Spanish, RetryLabel) => "Reintentar"
    (SimplifiedChinese, RetryLabel) => "重试"
    (TraditionalChinese, RetryLabel) => "重試"
    (Japanese, RetryLabel) => "再試行"
    (English, GitUnavailable) =>
      "Git is unavailable or this workspace is not a Git repository."
    (Spanish, GitUnavailable) =>
      "Git no está disponible o este espacio de trabajo no es un repositorio de Git."
    (SimplifiedChinese, GitUnavailable) =>
      "Git 不可用，或此工作区不是 Git 仓库。"
    (TraditionalChinese, GitUnavailable) =>
      "Git 不可用，或此工作區不是 Git 倉庫。"
    (Japanese, GitUnavailable) =>
      "Git が利用できないか、このワークスペースは Git リポジトリではありません。"
    (English, EmptyBranch) => "This branch has no commits."
    (Spanish, EmptyBranch) => "Esta rama no tiene commits."
    (SimplifiedChinese, EmptyBranch) => "此分支没有提交。"
    (TraditionalChinese, EmptyBranch) => "此分支沒有提交。"
    (Japanese, EmptyBranch) =>
      "このブランチにはコミットがありません。"
    (English, LoadingLabel) => "Loading…"
    (Spanish, LoadingLabel) => "Cargando…"
    (SimplifiedChinese, LoadingLabel) => "正在加载…"
    (TraditionalChinese, LoadingLabel) => "正在載入…"
    (Japanese, LoadingLabel) => "読み込み中…"
    (English, LoadMore) => "Load more"
    (Spanish, LoadMore) => "Cargar más"
    (SimplifiedChinese, LoadMore) => "加载更多"
    (TraditionalChinese, LoadMore) => "載入更多"
    (Japanese, LoadMore) => "さらに読み込む"
    (English, CommitHistory) => "Git commit history"
    (Spanish, CommitHistory) => "Historial de commits de Git"
    (SimplifiedChinese, CommitHistory) => "Git 提交历史"
    (TraditionalChinese, CommitHistory) => "Git 提交歷史"
    (Japanese, CommitHistory) => "Git コミット履歴"
    (English, LoadingChangedFiles) => "Loading changed files…"
    (Spanish, LoadingChangedFiles) => "Cargando archivos modificados…"
    (SimplifiedChinese, LoadingChangedFiles) => "正在加载更改的文件…"
    (TraditionalChinese, LoadingChangedFiles) =>
      "正在載入更改的檔案…"
    (Japanese, LoadingChangedFiles) =>
      "変更したファイルを読み込み中…"
    (English, NoWorkspaceChanges) => "No changes in this workspace."
    (Spanish, NoWorkspaceChanges) =>
      "No hay cambios en este espacio de trabajo."
    (SimplifiedChinese, NoWorkspaceChanges) => "此工作区没有更改。"
    (TraditionalChinese, NoWorkspaceChanges) => "此工作區沒有更改。"
    (Japanese, NoWorkspaceChanges) =>
      "このワークスペースには変更がありません。"
    (English, NoFilterMatches) => "No files match these filters."
    (Spanish, NoFilterMatches) => "Ningún archivo coincide con estos filtros."
    (SimplifiedChinese, NoFilterMatches) =>
      "没有符合筛选条件的文件。"
    (TraditionalChinese, NoFilterMatches) =>
      "沒有符合篩選條件的檔案。"
    (Japanese, NoFilterMatches) =>
      "フィルターに一致するファイルがありません。"
    (English, SubmoduleDiff) => "Git submodule cannot be shown as a text diff"
    (Spanish, SubmoduleDiff) =>
      "El submódulo de Git no se puede mostrar como diferencias de texto"
    (SimplifiedChinese, SubmoduleDiff) =>
      "Git 子模块无法显示为文本差异"
    (TraditionalChinese, SubmoduleDiff) =>
      "Git 子模組無法顯示為文字差異"
    (Japanese, SubmoduleDiff) =>
      "Git サブモジュールはテキスト差分として表示できません"
    (English, SymlinkDiff) => "Git symlink cannot be shown as a text diff"
    (Spanish, SymlinkDiff) =>
      "El enlace simbólico de Git no se puede mostrar como diferencias de texto"
    (SimplifiedChinese, SymlinkDiff) =>
      "Git 符号链接无法显示为文本差异"
    (TraditionalChinese, SymlinkDiff) =>
      "Git 符號連結無法顯示為文字差異"
    (Japanese, SymlinkDiff) =>
      "Git シンボリックリンクはテキスト差分として表示できません"
    (English, PathOutsideWorkspace) => "Original path is outside this workspace"
    (Spanish, PathOutsideWorkspace) =>
      "La ruta original está fuera de este espacio de trabajo"
    (SimplifiedChinese, PathOutsideWorkspace) =>
      "原始路径位于此工作区之外"
    (TraditionalChinese, PathOutsideWorkspace) =>
      "原始路徑位於此工作區之外"
    (Japanese, PathOutsideWorkspace) =>
      "元のパスはこのワークスペースの外にあります"
    (English, EmptyWorkspace) => "This workspace is empty."
    (Spanish, EmptyWorkspace) => "Este espacio de trabajo está vacío."
    (SimplifiedChinese, EmptyWorkspace) => "此工作区为空。"
    (TraditionalChinese, EmptyWorkspace) => "此工作區為空。"
    (Japanese, EmptyWorkspace) => "このワークスペースは空です。"
    (English, LoadingChanges) => "Loading changes…"
    (Spanish, LoadingChanges) => "Cargando cambios…"
    (SimplifiedChinese, LoadingChanges) => "正在加载更改…"
    (TraditionalChinese, LoadingChanges) => "正在載入更改…"
    (Japanese, LoadingChanges) => "変更を読み込み中…"
    (English, NoChangedFiles) => "No changed files."
    (Spanish, NoChangedFiles) => "No hay archivos modificados."
    (SimplifiedChinese, NoChangedFiles) => "没有更改的文件。"
    (TraditionalChinese, NoChangedFiles) => "沒有更改的檔案。"
    (Japanese, NoChangedFiles) =>
      "変更したファイルはありません。"
    (English, NoReviewableFiles) => "No reviewable text files"
    (Spanish, NoReviewableFiles) => "No hay archivos de texto para revisar"
    (SimplifiedChinese, NoReviewableFiles) => "没有可审阅的文本文件"
    (TraditionalChinese, NoReviewableFiles) => "沒有可審閱的文字檔案"
    (Japanese, NoReviewableFiles) =>
      "レビュー可能なテキストファイルがありません"
    (English, ChangedFiles) => "Changed files"
    (Spanish, ChangedFiles) => "Archivos modificados"
    (SimplifiedChinese, ChangedFiles) => "更改的文件"
    (TraditionalChinese, ChangedFiles) => "更改的檔案"
    (Japanese, ChangedFiles) => "変更したファイル"
    (English, ViewDiffPrefix) => "View diff: "
    (Spanish, ViewDiffPrefix) => "Ver diferencias: "
    (SimplifiedChinese, ViewDiffPrefix) => "查看差异："
    (TraditionalChinese, ViewDiffPrefix) => "檢視差異："
    (Japanese, ViewDiffPrefix) => "差分を表示："
    (English, OpenDiffPrefix) => "Open diff — "
    (Spanish, OpenDiffPrefix) => "Abrir diferencias — "
    (SimplifiedChinese, OpenDiffPrefix) => "打开差异 — "
    (TraditionalChinese, OpenDiffPrefix) => "開啟差異 — "
    (Japanese, OpenDiffPrefix) => "差分を開く — "
    (English, MarkUnreviewed) => "Mark unreviewed"
    (Spanish, MarkUnreviewed) => "Marcar como no revisado"
    (SimplifiedChinese, MarkUnreviewed) => "标为未审阅"
    (TraditionalChinese, MarkUnreviewed) => "標為未審閱"
    (Japanese, MarkUnreviewed) => "未レビューにする"
    (English, MarkReviewed) => "Mark reviewed"
    (Spanish, MarkReviewed) => "Marcar como revisado"
    (SimplifiedChinese, MarkReviewed) => "标为已审阅"
    (TraditionalChinese, MarkReviewed) => "標為已審閱"
    (Japanese, MarkReviewed) => "レビュー済みにする"
    (English, ReviewedPrefix) => "Reviewed: "
    (Spanish, ReviewedPrefix) => "Revisado: "
    (SimplifiedChinese, ReviewedPrefix) => "已审阅："
    (TraditionalChinese, ReviewedPrefix) => "已審閱："
    (Japanese, ReviewedPrefix) => "レビュー済み："
    (English, HideFileTree) => "Hide file tree"
    (Spanish, HideFileTree) => "Ocultar árbol de archivos"
    (SimplifiedChinese, HideFileTree) => "隐藏文件树"
    (TraditionalChinese, HideFileTree) => "隱藏檔案樹"
    (Japanese, HideFileTree) => "ファイルツリーを非表示"
    (English, ShowFileTree) => "Show file tree"
    (Spanish, ShowFileTree) => "Mostrar árbol de archivos"
    (SimplifiedChinese, ShowFileTree) => "显示文件树"
    (TraditionalChinese, ShowFileTree) => "顯示檔案樹"
    (Japanese, ShowFileTree) => "ファイルツリーを表示"
    (English, WorkspaceLabel) => "Workspace"
    (Spanish, WorkspaceLabel) => "Espacio de trabajo"
    (SimplifiedChinese, WorkspaceLabel) => "工作区"
    (TraditionalChinese, WorkspaceLabel) => "工作區"
    (Japanese, WorkspaceLabel) => "ワークスペース"
    (English, DiagramLabel) => "Diagram"
    (Spanish, DiagramLabel) => "Diagrama"
    (SimplifiedChinese, DiagramLabel) => "图表"
    (TraditionalChinese, DiagramLabel) => "圖表"
    (Japanese, DiagramLabel) => "図"
    (English, SourceLabel) => "Source"
    (Spanish, SourceLabel) => "Código fuente"
    (SimplifiedChinese, SourceLabel) => "源码"
    (TraditionalChinese, SourceLabel) => "原始碼"
    (Japanese, SourceLabel) => "ソース"
    (English, RenderedLabel) => "Rendered"
    (Spanish, RenderedLabel) => "Renderizado"
    (SimplifiedChinese, RenderedLabel) => "渲染"
    (TraditionalChinese, RenderedLabel) => "轉譯"
    (Japanese, RenderedLabel) => "レンダリング"
    (English, MarkdownView) => "Markdown view"
    (Spanish, MarkdownView) => "Vista de Markdown"
    (SimplifiedChinese, MarkdownView) => "Markdown 视图"
    (TraditionalChinese, MarkdownView) => "Markdown 檢視"
    (Japanese, MarkdownView) => "Markdown ビュー"
    (English, MoonModuleView) => "Moon module view"
    (Spanish, MoonModuleView) => "Vista de módulo MoonBit"
    (SimplifiedChinese, MoonModuleView) => "Moon 模块视图"
    (TraditionalChinese, MoonModuleView) => "Moon 模組檢視"
    (Japanese, MoonModuleView) => "Moon モジュールビュー"
    (English, DependencyGraph) => "Dependency graph"
    (Spanish, DependencyGraph) => "Grafo de dependencias"
    (SimplifiedChinese, DependencyGraph) => "依赖图"
    (TraditionalChinese, DependencyGraph) => "依賴圖"
    (Japanese, DependencyGraph) => "依存関係グラフ"
    (English, LineLabel) => "Line"
    (Spanish, LineLabel) => "Línea"
    (SimplifiedChinese, LineLabel) => "行"
    (TraditionalChinese, LineLabel) => "行"
    (Japanese, LineLabel) => "行"
    (English, TokenLabel) => "Token"
    (Spanish, TokenLabel) => "Token"
    (SimplifiedChinese, TokenLabel) => "词元"
    (TraditionalChinese, TokenLabel) => "詞元"
    (Japanese, TokenLabel) => "トークン"
    (English, TreeLabel) => "Tree"
    (Spanish, TreeLabel) => "Árbol"
    (SimplifiedChinese, TreeLabel) => "语法树"
    (TraditionalChinese, TreeLabel) => "語法樹"
    (Japanese, TreeLabel) => "構文木"
    (English, ShowFile) => "Show file"
    (Spanish, ShowFile) => "Mostrar archivo"
    (SimplifiedChinese, ShowFile) => "显示文件"
    (TraditionalChinese, ShowFile) => "顯示檔案"
    (Japanese, ShowFile) => "ファイルを表示"
    (English, FileView) => "File view"
    (Spanish, FileView) => "Vista de archivo"
    (SimplifiedChinese, FileView) => "文件视图"
    (TraditionalChinese, FileView) => "檔案檢視"
    (Japanese, FileView) => "ファイルビュー"
    (English, FileLabel) => "File"
    (Spanish, FileLabel) => "Archivo"
    (SimplifiedChinese, FileLabel) => "文件"
    (TraditionalChinese, FileLabel) => "檔案"
    (Japanese, FileLabel) => "ファイル"
    (English, ReviewMode) => "Review mode"
    (Spanish, ReviewMode) => "Modo de revisión"
    (SimplifiedChinese, ReviewMode) => "审阅模式"
    (TraditionalChinese, ReviewMode) => "審閱模式"
    (Japanese, ReviewMode) => "レビューモード"
    (English, ComparisonAlgorithm) => "Comparison algorithm"
    (Spanish, ComparisonAlgorithm) => "Algoritmo de comparación"
    (SimplifiedChinese, ComparisonAlgorithm) => "比较算法"
    (TraditionalChinese, ComparisonAlgorithm) => "比較演算法"
    (Japanese, ComparisonAlgorithm) => "比較アルゴリズム"
    (English, AvailableDiff) => "Available in diff view"
    (Spanish, AvailableDiff) => "Disponible en la vista de diferencias"
    (SimplifiedChinese, AvailableDiff) => "在差异视图中可用"
    (TraditionalChinese, AvailableDiff) => "在差異檢視中可用"
    (Japanese, AvailableDiff) => "差分ビューで利用可能"
    (English, AvailableTokenTree) => "Available in Token and Tree diff"
    (Spanish, AvailableTokenTree) =>
      "Disponible en diferencias por tokens y árbol"
    (SimplifiedChinese, AvailableTokenTree) =>
      "在词元和语法树差异中可用"
    (TraditionalChinese, AvailableTokenTree) =>
      "在詞元和語法樹差異中可用"
    (Japanese, AvailableTokenTree) =>
      "トークン差分と構文木差分で利用可能"
    (English, IncludeComments) => "Include comments in the comparison"
    (Spanish, IncludeComments) => "Incluir comentarios en la comparación"
    (SimplifiedChinese, IncludeComments) => "比较时包含注释"
    (TraditionalChinese, IncludeComments) => "比較時包含註釋"
    (Japanese, IncludeComments) => "比較にコメントを含める"
    (English, IgnoreCommentChanges) => "Ignore comment-only changes"
    (Spanish, IgnoreCommentChanges) => "Ignorar cambios solo en comentarios"
    (SimplifiedChinese, IgnoreCommentChanges) =>
      "忽略仅涉及注释的更改"
    (TraditionalChinese, IgnoreCommentChanges) =>
      "忽略僅涉及註釋的更改"
    (Japanese, IgnoreCommentChanges) => "コメントのみの変更を無視"
    (English, IgnoreComments) => "Ignore comments"
    (Spanish, IgnoreComments) => "Ignorar comentarios"
    (SimplifiedChinese, IgnoreComments) => "忽略注释"
    (TraditionalChinese, IgnoreComments) => "忽略註釋"
    (Japanese, IgnoreComments) => "コメントを無視"
    (English, CommentsIgnored) => "Comments: ignored"
    (Spanish, CommentsIgnored) => "Comentarios: ignorados"
    (SimplifiedChinese, CommentsIgnored) => "注释：已忽略"
    (TraditionalChinese, CommentsIgnored) => "註釋：已忽略"
    (Japanese, CommentsIgnored) => "コメント：無視"
    (English, CommentsIncluded) => "Comments: included"
    (Spanish, CommentsIncluded) => "Comentarios: incluidos"
    (SimplifiedChinese, CommentsIncluded) => "注释：已包含"
    (TraditionalChinese, CommentsIncluded) => "註釋：已包含"
    (Japanese, CommentsIncluded) => "コメント：含む"
    (English, IncludeTests) => "Include tests in the comparison"
    (Spanish, IncludeTests) => "Incluir pruebas en la comparación"
    (SimplifiedChinese, IncludeTests) => "比较时包含测试"
    (TraditionalChinese, IncludeTests) => "比較時包含測試"
    (Japanese, IncludeTests) => "比較にテストを含める"
    (English, IgnoreTestBlocks) => "Ignore MoonBit test blocks"
    (Spanish, IgnoreTestBlocks) => "Ignorar bloques de prueba de MoonBit"
    (SimplifiedChinese, IgnoreTestBlocks) => "忽略 MoonBit 测试块"
    (TraditionalChinese, IgnoreTestBlocks) => "忽略 MoonBit 測試塊"
    (Japanese, IgnoreTestBlocks) => "MoonBit テストブロックを無視"
    (English, IgnoreTests) => "Ignore tests"
    (Spanish, IgnoreTests) => "Ignorar pruebas"
    (SimplifiedChinese, IgnoreTests) => "忽略测试"
    (TraditionalChinese, IgnoreTests) => "忽略測試"
    (Japanese, IgnoreTests) => "テストを無視"
    (English, TestsIgnored) => "Tests: ignored"
    (Spanish, TestsIgnored) => "Pruebas: ignoradas"
    (SimplifiedChinese, TestsIgnored) => "测试：已忽略"
    (TraditionalChinese, TestsIgnored) => "測試：已忽略"
    (Japanese, TestsIgnored) => "テスト：無視"
    (English, TestsIncluded) => "Tests: included"
    (Spanish, TestsIncluded) => "Pruebas: incluidas"
    (SimplifiedChinese, TestsIncluded) => "测试：已包含"
    (TraditionalChinese, TestsIncluded) => "測試：已包含"
    (Japanese, TestsIncluded) => "テスト：含む"
    (English, PreviousChangeShortcut) => "Previous change (p)"
    (Spanish, PreviousChangeShortcut) => "Cambio anterior (p)"
    (SimplifiedChinese, PreviousChangeShortcut) => "上一处更改（p）"
    (TraditionalChinese, PreviousChangeShortcut) => "上一處更改（p）"
    (Japanese, PreviousChangeShortcut) => "前の変更（p）"
    (English, PreviousChange) => "Previous change"
    (Spanish, PreviousChange) => "Cambio anterior"
    (SimplifiedChinese, PreviousChange) => "上一处更改"
    (TraditionalChinese, PreviousChange) => "上一處更改"
    (Japanese, PreviousChange) => "前の変更"
    (English, NextChangeShortcut) => "Next change (n)"
    (Spanish, NextChangeShortcut) => "Siguiente cambio (n)"
    (SimplifiedChinese, NextChangeShortcut) => "下一处更改（n）"
    (TraditionalChinese, NextChangeShortcut) => "下一處更改（n）"
    (Japanese, NextChangeShortcut) => "次の変更（n）"
    (English, NextChange) => "Next change"
    (Spanish, NextChange) => "Siguiente cambio"
    (SimplifiedChinese, NextChange) => "下一处更改"
    (TraditionalChinese, NextChange) => "下一處更改"
    (Japanese, NextChange) => "次の変更"
    (English, DiffNavigation) => "Diff change navigation"
    (Spanish, DiffNavigation) => "Navegación por diferencias"
    (SimplifiedChinese, DiffNavigation) => "差异更改导航"
    (TraditionalChinese, DiffNavigation) => "差異更改導航"
    (Japanese, DiffNavigation) => "差分の変更箇所を移動"
    (English, FileReviewed) => "File is marked reviewed"
    (Spanish, FileReviewed) => "El archivo está marcado como revisado"
    (SimplifiedChinese, FileReviewed) => "文件已标为已审阅"
    (TraditionalChinese, FileReviewed) => "檔案已標為已審閱"
    (Japanese, FileReviewed) => "ファイルはレビュー済みです"
    (English, MarkHunkUnviewed) => "Mark this hunk unviewed"
    (Spanish, MarkHunkUnviewed) => "Marcar este bloque como no visto"
    (SimplifiedChinese, MarkHunkUnviewed) => "将此差异块标为未查看"
    (TraditionalChinese, MarkHunkUnviewed) => "將此差異塊標為未檢視"
    (Japanese, MarkHunkUnviewed) =>
      "この差分ブロックを未確認にする"
    (English, MarkHunkViewed) => "Mark this hunk viewed"
    (Spanish, MarkHunkViewed) => "Marcar este bloque como visto"
    (SimplifiedChinese, MarkHunkViewed) => "将此差异块标为已查看"
    (TraditionalChinese, MarkHunkViewed) => "將此差異塊標為已檢視"
    (Japanese, MarkHunkViewed) =>
      "この差分ブロックを確認済みにする"
    (English, MarkHunkUnviewedShortcut) => "Mark this hunk unviewed (m)"
    (Spanish, MarkHunkUnviewedShortcut) =>
      "Marcar este bloque como no visto (m)"
    (SimplifiedChinese, MarkHunkUnviewedShortcut) =>
      "将此差异块标为未查看（m）"
    (TraditionalChinese, MarkHunkUnviewedShortcut) =>
      "將此差異塊標為未檢視（m）"
    (Japanese, MarkHunkUnviewedShortcut) =>
      "この差分ブロックを未確認にする（m）"
    (English, MarkHunkViewedShortcut) => "Mark this hunk viewed (m)"
    (Spanish, MarkHunkViewedShortcut) => "Marcar este bloque como visto (m)"
    (SimplifiedChinese, MarkHunkViewedShortcut) =>
      "将此差异块标为已查看（m）"
    (TraditionalChinese, MarkHunkViewedShortcut) =>
      "將此差異塊標為已檢視（m）"
    (Japanese, MarkHunkViewedShortcut) =>
      "この差分ブロックを確認済みにする（m）"
    (English, HunkViewed) => "Hunk viewed"
    (Spanish, HunkViewed) => "Bloque visto"
    (SimplifiedChinese, HunkViewed) => "差异块已查看"
    (TraditionalChinese, HunkViewed) => "差異塊已檢視"
    (Japanese, HunkViewed) => "差分ブロックは確認済み"
    (English, UnmarkHunkViewed) => "Unmark hunk viewed"
    (Spanish, UnmarkHunkViewed) => "Desmarcar bloque como visto"
    (SimplifiedChinese, UnmarkHunkViewed) => "取消差异块已查看标记"
    (TraditionalChinese, UnmarkHunkViewed) => "取消差異塊已檢視標記"
    (Japanese, UnmarkHunkViewed) =>
      "差分ブロックの確認済みマークを解除"
    (English, MarkHunkViewedLabel) => "Mark hunk viewed"
    (Spanish, MarkHunkViewedLabel) => "Marcar bloque como visto"
    (SimplifiedChinese, MarkHunkViewedLabel) => "标记差异块已查看"
    (TraditionalChinese, MarkHunkViewedLabel) => "標記差異塊已檢視"
    (Japanese, MarkHunkViewedLabel) =>
      "差分ブロックを確認済みにする"
    (English, MarkViewed) => "Mark viewed"
    (Spanish, MarkViewed) => "Marcar como visto"
    (SimplifiedChinese, MarkViewed) => "标为已查看"
    (TraditionalChinese, MarkViewed) => "標為已檢視"
    (Japanese, MarkViewed) => "確認済みにする"
    (English, DiffLayout) => "Diff layout"
    (Spanish, DiffLayout) => "Disposición de diferencias"
    (SimplifiedChinese, DiffLayout) => "差异布局"
    (TraditionalChinese, DiffLayout) => "差異佈局"
    (Japanese, DiffLayout) => "差分レイアウト"
    (English, SideBySideHint) => "Use side-by-side diff layout"
    (Spanish, SideBySideHint) => "Usar disposición de diferencias en paralelo"
    (SimplifiedChinese, SideBySideHint) => "使用并排差异布局"
    (TraditionalChinese, SideBySideHint) => "使用並排差異佈局"
    (Japanese, SideBySideHint) => "左右比較レイアウトを使用"
    (English, SplitDiffLayout) => "Split diff layout"
    (Spanish, SplitDiffLayout) => "Disposición de diferencias en paralelo"
    (SimplifiedChinese, SplitDiffLayout) => "并排差异布局"
    (TraditionalChinese, SplitDiffLayout) => "並排差異佈局"
    (Japanese, SplitDiffLayout) => "左右比較レイアウト"
    (English, SplitLabel) => "Split"
    (Spanish, SplitLabel) => "En paralelo"
    (SimplifiedChinese, SplitLabel) => "并排"
    (TraditionalChinese, SplitLabel) => "並排"
    (Japanese, SplitLabel) => "左右比較"
    (English, UnifiedDiffHint) => "Use unified diff layout"
    (Spanish, UnifiedDiffHint) => "Usar disposición de diferencias unificada"
    (SimplifiedChinese, UnifiedDiffHint) => "使用统一差异布局"
    (TraditionalChinese, UnifiedDiffHint) => "使用統一差異佈局"
    (Japanese, UnifiedDiffHint) => "統合差分レイアウトを使用"
    (English, UnifiedDiffLayout) => "Unified diff layout"
    (Spanish, UnifiedDiffLayout) => "Disposición de diferencias unificada"
    (SimplifiedChinese, UnifiedDiffLayout) => "统一差异布局"
    (TraditionalChinese, UnifiedDiffLayout) => "統一差異佈局"
    (Japanese, UnifiedDiffLayout) => "統合差分レイアウト"
    (English, UnifiedLabel) => "Unified"
    (Spanish, UnifiedLabel) => "Unificada"
    (SimplifiedChinese, UnifiedLabel) => "统一"
    (TraditionalChinese, UnifiedLabel) => "統一"
    (Japanese, UnifiedLabel) => "統合"
    (English, EmptyFolder) => "This folder is empty."
    (Spanish, EmptyFolder) => "Esta carpeta está vacía."
    (SimplifiedChinese, EmptyFolder) => "此文件夹为空。"
    (TraditionalChinese, EmptyFolder) => "此資料夾為空。"
    (Japanese, EmptyFolder) => "このフォルダーは空です。"
    (English, CannotLoadFolder) => "Could not load this folder."
    (Spanish, CannotLoadFolder) => "No se pudo cargar esta carpeta."
    (SimplifiedChinese, CannotLoadFolder) => "无法加载此文件夹。"
    (TraditionalChinese, CannotLoadFolder) => "無法載入此資料夾。"
    (Japanese, CannotLoadFolder) =>
      "このフォルダーを読み込めません。"
    (English, RefreshingLabel) => "Refreshing…"
    (Spanish, RefreshingLabel) => "Actualizando…"
    (SimplifiedChinese, RefreshingLabel) => "正在刷新…"
    (TraditionalChinese, RefreshingLabel) => "正在重新整理…"
    (Japanese, RefreshingLabel) => "更新中…"
    (English, ReturnReviewQueue) =>
      "Return this changed file to the review queue"
    (Spanish, ReturnReviewQueue) =>
      "Devolver este archivo modificado a la cola de revisión"
    (SimplifiedChinese, ReturnReviewQueue) =>
      "将此更改文件放回审阅队列"
    (TraditionalChinese, ReturnReviewQueue) =>
      "將此更改檔案放回審閱佇列"
    (Japanese, ReturnReviewQueue) =>
      "この変更ファイルをレビュー待ちに戻す"
    (English, MarkChangedReviewed) => "Mark this changed file as reviewed"
    (Spanish, MarkChangedReviewed) =>
      "Marcar este archivo modificado como revisado"
    (SimplifiedChinese, MarkChangedReviewed) =>
      "将此更改文件标为已审阅"
    (TraditionalChinese, MarkChangedReviewed) =>
      "將此更改檔案標為已審閱"
    (Japanese, MarkChangedReviewed) =>
      "この変更ファイルをレビュー済みにする"
    (English, MarkFileUnreviewed) => "Mark file unreviewed"
    (Spanish, MarkFileUnreviewed) => "Marcar archivo como no revisado"
    (SimplifiedChinese, MarkFileUnreviewed) => "将文件标为未审阅"
    (TraditionalChinese, MarkFileUnreviewed) => "將檔案標為未審閱"
    (Japanese, MarkFileUnreviewed) => "ファイルを未レビューにする"
    (English, MarkFileReviewed) => "Mark file reviewed"
    (Spanish, MarkFileReviewed) => "Marcar archivo como revisado"
    (SimplifiedChinese, MarkFileReviewed) => "将文件标为已审阅"
    (TraditionalChinese, MarkFileReviewed) => "將檔案標為已審閱"
    (Japanese, MarkFileReviewed) => "ファイルをレビュー済みにする"
    (English, ViewFile) => "View file"
    (Spanish, ViewFile) => "Ver archivo"
    (SimplifiedChinese, ViewFile) => "查看文件"
    (TraditionalChinese, ViewFile) => "檢視檔案"
    (Japanese, ViewFile) => "ファイルを表示"
    (English, ReturnSourcePreview) =>
      "Return to the source preview and quick-diff gutter"
    (Spanish, ReturnSourcePreview) =>
      "Volver a la vista previa del código y al margen de diferencias rápidas"
    (SimplifiedChinese, ReturnSourcePreview) =>
      "返回源码预览和快速差异边栏"
    (TraditionalChinese, ReturnSourcePreview) =>
      "返回原始碼預覽和快速差異邊欄"
    (Japanese, ReturnSourcePreview) =>
      "ソースプレビューとクイック差分バーに戻る"
    (English, ViewFullDiff) => "View full diff"
    (Spanish, ViewFullDiff) => "Ver diferencias completas"
    (SimplifiedChinese, ViewFullDiff) => "查看完整差异"
    (TraditionalChinese, ViewFullDiff) => "檢視完整差異"
    (Japanese, ViewFullDiff) => "差分全体を表示"
    (English, FullDiffHint) => "Open the full diff against the review baseline"
    (Spanish, FullDiffHint) =>
      "Abrir las diferencias completas respecto a la base de revisión"
    (SimplifiedChinese, FullDiffHint) =>
      "打开相对于审阅基准的完整差异"
    (TraditionalChinese, FullDiffHint) =>
      "開啟相對於審閱基準的完整差異"
    (Japanese, FullDiffHint) => "レビュー基準との差分全体を開く"
    (English, DeletedBaseline) => "Deleted · baseline"
    (Spanish, DeletedBaseline) => "Eliminado · base"
    (SimplifiedChinese, DeletedBaseline) => "已删除 · 基准"
    (TraditionalChinese, DeletedBaseline) => "已刪除 · 基準"
    (Japanese, DeletedBaseline) => "削除済み · 基準"
    (English, DeletedBaselineHint) =>
      "Deleted in the working tree; showing the review baseline"
    (Spanish, DeletedBaselineHint) =>
      "Eliminado del árbol de trabajo; se muestra la base de revisión"
    (SimplifiedChinese, DeletedBaselineHint) =>
      "工作树中已删除，正在显示审阅基准"
    (TraditionalChinese, DeletedBaselineHint) =>
      "工作樹中已刪除，正在顯示審閱基準"
    (Japanese, DeletedBaselineHint) =>
      "ワークツリーでは削除済みのため、レビュー基準を表示しています"
    (English, WorkingUnavailable) => "Working unavailable · baseline"
    (Spanish, WorkingUnavailable) => "Archivo de trabajo no disponible · base"
    (SimplifiedChinese, WorkingUnavailable) => "工作副本不可用 · 基准"
    (TraditionalChinese, WorkingUnavailable) =>
      "工作副本不可用 · 基準"
    (Japanese, WorkingUnavailable) =>
      "作業コピーを取得できません · 基準"
    (English, WorkingUnavailableHint) =>
      "The working-tree file could not be read; showing the review baseline"
    (Spanish, WorkingUnavailableHint) =>
      "No se pudo leer el archivo del árbol de trabajo; se muestra la base de revisión"
    (SimplifiedChinese, WorkingUnavailableHint) =>
      "无法读取工作树文件，正在显示审阅基准"
    (TraditionalChinese, WorkingUnavailableHint) =>
      "無法讀取工作樹檔案，正在顯示審閱基準"
    (Japanese, WorkingUnavailableHint) =>
      "ワークツリーのファイルを読み取れないため、レビュー基準を表示しています"
    (English, DiffUnavailable) => "Diff unavailable"
    (Spanish, DiffUnavailable) => "Diferencias no disponibles"
    (SimplifiedChinese, DiffUnavailable) => "差异不可用"
    (TraditionalChinese, DiffUnavailable) => "差異不可用"
    (Japanese, DiffUnavailable) => "差分を取得できません"
    (English, NotTextPreview) =>
      "The working-tree file cannot be previewed as text"
    (Spanish, NotTextPreview) =>
      "El archivo del árbol de trabajo no se puede previsualizar como texto"
    (SimplifiedChinese, NotTextPreview) =>
      "工作树文件无法作为文本预览"
    (TraditionalChinese, NotTextPreview) =>
      "工作樹檔案無法作為文字預覽"
    (Japanese, NotTextPreview) =>
      "ワークツリーのファイルをテキストとしてプレビューできません"
    (English, DeletedNoBaseline) => "Deleted · no baseline"
    (Spanish, DeletedNoBaseline) => "Eliminado · sin base"
    (SimplifiedChinese, DeletedNoBaseline) => "已删除 · 无基准"
    (TraditionalChinese, DeletedNoBaseline) => "已刪除 · 無基準"
    (Japanese, DeletedNoBaseline) => "削除済み · 基準なし"
    (English, NoBaseline) => "No review baseline is available to preview"
    (Spanish, NoBaseline) =>
      "No hay una base de revisión disponible para previsualizar"
    (SimplifiedChinese, NoBaseline) => "没有可预览的审阅基准"
    (TraditionalChinese, NoBaseline) => "沒有可預覽的審閱基準"
    (Japanese, NoBaseline) =>
      "プレビューできるレビュー基準がありません"
    (English, RenderedNoGutter) => "Rendered · no gutter"
    (Spanish, RenderedNoGutter) => "Renderizado · sin margen"
    (SimplifiedChinese, RenderedNoGutter) => "已渲染 · 无差异边栏"
    (TraditionalChinese, RenderedNoGutter) => "已渲染 · 無差異邊欄"
    (Japanese, RenderedNoGutter) =>
      "レンダリング表示 · 差分バーなし"
    (English, MarkdownGutterHint) =>
      "Rendered Markdown does not expose source diff decorations"
    (Spanish, MarkdownGutterHint) =>
      "El Markdown renderizado no muestra indicadores de diferencias del código fuente"
    (SimplifiedChinese, MarkdownGutterHint) =>
      "渲染后的 Markdown 不显示源码差异标记"
    (TraditionalChinese, MarkdownGutterHint) =>
      "渲染後的 Markdown 不顯示原始碼差異標記"
    (Japanese, MarkdownGutterHint) =>
      "レンダリングした Markdown ではソースの差分マークを表示しません"
    (English, NewMarkdownHint) =>
      "New Markdown has no baseline; preview doesn't show diff markers"
    (Spanish, NewMarkdownHint) =>
      "El nuevo Markdown no tiene base; la vista previa no muestra diferencias"
    (SimplifiedChinese, NewMarkdownHint) =>
      "新 Markdown 无审阅基准，预览不显示差异标记"
    (TraditionalChinese, NewMarkdownHint) =>
      "新 Markdown 無審閱基準，預覽不顯示差異標記"
    (Japanese, NewMarkdownHint) =>
      "新規 Markdown は比較基準がないため、プレビューに差分は表示されません"
    (English, DiffBaseline) => "Diff vs baseline"
    (Spanish, DiffBaseline) => "Diferencias respecto a la base"
    (SimplifiedChinese, DiffBaseline) => "相对于基准的差异"
    (TraditionalChinese, DiffBaseline) => "相對於基準的差異"
    (Japanese, DiffBaseline) => "基準との差分"
    (English, QuickDiffBaseline) => "Quick diff against the review baseline"
    (Spanish, QuickDiffBaseline) =>
      "Diferencias rápidas respecto a la base de revisión"
    (SimplifiedChinese, QuickDiffBaseline) =>
      "相对于审阅基准的快速差异"
    (TraditionalChinese, QuickDiffBaseline) =>
      "相對於審閱基準的快速差異"
    (Japanese, QuickDiffBaseline) =>
      "レビュー基準とのクイック差分"
    (English, NewNoBaseline) => "New · no baseline"
    (Spanish, NewNoBaseline) => "Nuevo · sin base"
    (SimplifiedChinese, NewNoBaseline) => "新文件 · 无基准"
    (TraditionalChinese, NewNoBaseline) => "新檔案 · 無基準"
    (Japanese, NewNoBaseline) => "新規ファイル · 基準なし"
    (English, NewBaselineHint) =>
      "New file compared with an empty review baseline"
    (Spanish, NewBaselineHint) =>
      "Archivo nuevo comparado con una base de revisión vacía"
    (SimplifiedChinese, NewBaselineHint) =>
      "将新文件与空审阅基准比较"
    (TraditionalChinese, NewBaselineHint) =>
      "將新檔案與空審閱基準比較"
    (Japanese, NewBaselineHint) =>
      "新規ファイルを空のレビュー基準と比較"
    (English, BinaryBaseline) => "The review baseline is binary"
    (Spanish, BinaryBaseline) => "La base de revisión es binaria"
    (SimplifiedChinese, BinaryBaseline) => "审阅基准为二进制文件"
    (TraditionalChinese, BinaryBaseline) => "審閱基準為二進位檔案"
    (Japanese, BinaryBaseline) =>
      "レビュー基準はバイナリファイルです"
    (English, LargeBaseline) => "The review baseline is too large"
    (Spanish, LargeBaseline) => "La base de revisión es demasiado grande"
    (SimplifiedChinese, LargeBaseline) => "审阅基准过大"
    (TraditionalChinese, LargeBaseline) => "審閱基準過大"
    (Japanese, LargeBaseline) => "レビュー基準が大きすぎます"
    (English, BaselineFailedPrefix) => "Could not load review baseline: "
    (Spanish, BaselineFailedPrefix) =>
      "No se pudo cargar la base de revisión: "
    (SimplifiedChinese, BaselineFailedPrefix) => "无法加载审阅基准："
    (TraditionalChinese, BaselineFailedPrefix) => "無法載入審閱基準："
    (Japanese, BaselineFailedPrefix) =>
      "レビュー基準を読み込めません："
    (English, FullDiff) => "Full diff"
    (Spanish, FullDiff) => "Diferencias completas"
    (SimplifiedChinese, FullDiff) => "完整差异"
    (TraditionalChinese, FullDiff) => "完整差異"
    (Japanese, FullDiff) => "差分全体"
    (English, FilteringCommit) => "Filtering commit "
    (Spanish, FilteringCommit) => "Filtrando commit "
    (SimplifiedChinese, FilteringCommit) => "筛选提交 "
    (TraditionalChinese, FilteringCommit) => "篩選提交 "
    (Japanese, FilteringCommit) => "コミットを絞り込み："
    (English, FilteringWorkingTree) => "Filtering working tree"
    (Spanish, FilteringWorkingTree) => "Filtrando árbol de trabajo"
    (SimplifiedChinese, FilteringWorkingTree) => "筛选工作树"
    (TraditionalChinese, FilteringWorkingTree) => "篩選工作樹"
    (Japanese, FilteringWorkingTree) => "ワークツリーを絞り込み"
    (English, FilterFilesPath) => "Filter files by path"
    (Spanish, FilterFilesPath) => "Filtrar archivos por ruta"
    (SimplifiedChinese, FilterFilesPath) => "按路径筛选文件"
    (TraditionalChinese, FilterFilesPath) => "按路徑篩選檔案"
    (Japanese, FilterFilesPath) => "パスでファイルを絞り込む"
    (English, FilterChangedPath) => "Filter changed files by path"
    (Spanish, FilterChangedPath) => "Filtrar archivos modificados por ruta"
    (SimplifiedChinese, FilterChangedPath) => "按路径筛选更改的文件"
    (TraditionalChinese, FilterChangedPath) => "按路徑篩選更改的檔案"
    (Japanese, FilterChangedPath) =>
      "パスで変更ファイルを絞り込む"
    (English, ClearFilters) => "Clear file filters"
    (Spanish, ClearFilters) => "Borrar filtros de archivos"
    (SimplifiedChinese, ClearFilters) => "清除文件筛选条件"
    (TraditionalChinese, ClearFilters) => "清除檔案篩選條件"
    (Japanese, ClearFilters) => "ファイルのフィルターをクリア"
    (English, ClearLabel) => "Clear"
    (Spanish, ClearLabel) => "Borrar"
    (SimplifiedChinese, ClearLabel) => "清除"
    (TraditionalChinese, ClearLabel) => "清除"
    (Japanese, ClearLabel) => "クリア"
    (English, FileTypes) => "File types"
    (Spanish, FileTypes) => "Tipos de archivo"
    (SimplifiedChinese, FileTypes) => "文件类型"
    (TraditionalChinese, FileTypes) => "檔案類型"
    (Japanese, FileTypes) => "ファイルの種類"
    (English, NoFileTypes) => "File types: none"
    (Spanish, NoFileTypes) => "Tipos de archivo: ninguno"
    (SimplifiedChinese, NoFileTypes) => "文件类型：无"
    (TraditionalChinese, NoFileTypes) => "檔案類型：無"
    (Japanese, NoFileTypes) => "ファイルの種類：なし"
    (English, FilterExtensionPrefix) => "Filter by file extension, "
    (Spanish, FilterExtensionPrefix) => "Filtrar por extensión de archivo, "
    (SimplifiedChinese, FilterExtensionPrefix) => "按文件扩展名筛选，"
    (TraditionalChinese, FilterExtensionPrefix) => "按副檔名篩選，"
    (Japanese, FilterExtensionPrefix) => "拡張子で絞り込み、"
    (English, AllFileTypes) => "all file types"
    (Spanish, AllFileTypes) => "todos los tipos de archivo"
    (SimplifiedChinese, AllFileTypes) => "所有文件类型"
    (TraditionalChinese, AllFileTypes) => "所有檔案類型"
    (Japanese, AllFileTypes) => "すべてのファイルの種類"
    (English, NoChangedTypes) => "No changed file types"
    (Spanish, NoChangedTypes) => "No hay tipos de archivos modificados"
    (SimplifiedChinese, NoChangedTypes) => "没有更改的文件类型"
    (TraditionalChinese, NoChangedTypes) => "沒有更改的檔案類型"
    (Japanese, NoChangedTypes) =>
      "変更されたファイルの種類はありません"
    (English, WholeFile) => "Whole file"
    (Spanish, WholeFile) => "Archivo completo"
    (SimplifiedChinese, WholeFile) => "整个文件"
    (TraditionalChinese, WholeFile) => "整個檔案"
    (Japanese, WholeFile) => "ファイル全体"
    (English, LexicalFallback) => "Lexical fallback"
    (Spanish, LexicalFallback) => "Alternativa léxica"
    (SimplifiedChinese, LexicalFallback) => "词法回退"
    (TraditionalChinese, LexicalFallback) => "詞法回退"
    (Japanese, LexicalFallback) => "字句比較にフォールバック"
    (English, SectioningFallback) => "Sectioning fallback"
    (Spanish, SectioningFallback) => "Alternativa por secciones"
    (SimplifiedChinese, SectioningFallback) => "分段回退"
    (TraditionalChinese, SectioningFallback) => "分段回退"
    (Japanese, SectioningFallback) =>
      "セクション比較にフォールバック"
    (English, SectionLexicalFallback) => "Section lexical fallback"
    (Spanish, SectionLexicalFallback) => "Alternativa léxica por secciones"
    (SimplifiedChinese, SectionLexicalFallback) => "分段词法回退"
    (TraditionalChinese, SectionLexicalFallback) => "分段詞法回退"
    (Japanese, SectionLexicalFallback) =>
      "セクションごとの字句比較にフォールバック"
    (English, SectionDiffFallback) => "Section diff fallback"
    (Spanish, SectionDiffFallback) => "Alternativa de diferencias por secciones"
    (SimplifiedChinese, SectionDiffFallback) => "分段差异回退"
    (TraditionalChinese, SectionDiffFallback) => "分段差異回退"
    (Japanese, SectionDiffFallback) =>
      "セクションごとの差分にフォールバック"
    (English, NoStructuralText) =>
      "No structural changes found. Switch to Token or Line to inspect text."
    (Spanish, NoStructuralText) =>
      "No se encontraron cambios estructurales. Cambia a Token o Línea para examinar el texto."
    (SimplifiedChinese, NoStructuralText) =>
      "未发现结构更改。切换到词元或行差异以检查文本。"
    (TraditionalChinese, NoStructuralText) =>
      "未發現結構更改。切換到詞元或行差異以檢查文字。"
    (Japanese, NoStructuralText) =>
      "構造上の変更はありません。テキストを確認するにはトークン差分または行差分に切り替えてください。"
    (English, NoTokenChanges) => "No token changes found."
    (Spanish, NoTokenChanges) => "No se encontraron cambios en tokens."
    (SimplifiedChinese, NoTokenChanges) => "未发现词元更改。"
    (TraditionalChinese, NoTokenChanges) => "未發現詞元更改。"
    (Japanese, NoTokenChanges) => "トークンの変更はありません。"
    (English, NoStructuralToken) =>
      "No structural changes found. Switch to Token to view text changes."
    (Spanish, NoStructuralToken) =>
      "No se encontraron cambios estructurales. Cambia a Token para ver los cambios de texto."
    (SimplifiedChinese, NoStructuralToken) =>
      "未发现结构更改。切换到词元差异以查看文本更改。"
    (TraditionalChinese, NoStructuralToken) =>
      "未發現結構更改。切換到詞元差異以檢視文字更改。"
    (Japanese, NoStructuralToken) =>
      "構造上の変更はありません。テキストの変更を見るにはトークン差分に切り替えてください。"
    (English, NoDeclarationChanges) =>
      "No declaration token changes. Switch to Line to view the full file."
    (Spanish, NoDeclarationChanges) =>
      "Sin cambios en tokens de declaraciones. Cambia a Línea para ver el archivo."
    (SimplifiedChinese, NoDeclarationChanges) =>
      "无声明内词元更改，可切至行差异查看完整文件。"
    (TraditionalChinese, NoDeclarationChanges) =>
      "無宣告內詞元更改，可切至行差異檢視完整檔案。"
    (Japanese, NoDeclarationChanges) =>
      "宣言内のトークン変更なし。全体は行差分で確認してください。"
    (English, ReorderedDeclarations) =>
      "Top-level declarations reordered; each keeps its own diff view."
    (Spanish, ReorderedDeclarations) =>
      "Declaraciones reordenadas; cada una conserva su propia vista de diferencias."
    (SimplifiedChinese, ReorderedDeclarations) =>
      "顶层声明顺序已变，各声明仍保持独立差异视图。"
    (TraditionalChinese, ReorderedDeclarations) =>
      "頂層宣告順序已變，各宣告仍保持獨立差異檢視。"
    (Japanese, ReorderedDeclarations) =>
      "最上位宣言の順序が変更されています（各宣言ごとに差分表示）。"
    (English, NoSectionChanges) =>
      "No semantic section changes. Switch to Line to view the full file."
    (Spanish, NoSectionChanges) =>
      "Sin cambios en secciones semánticas. Cambia a Línea para ver el archivo."
    (SimplifiedChinese, NoSectionChanges) =>
      "无语义分段更改，可切至行差异查看完整文件。"
    (TraditionalChinese, NoSectionChanges) =>
      "無語義分段更改，可切至行差異檢視完整檔案。"
    (Japanese, NoSectionChanges) =>
      "セクション変更なし。全体は行差分で確認してください。"
    (English, InvalidSemanticResult) =>
      "Invalid semantic diff. Switch to Line to view the full file."
    (Spanish, InvalidSemanticResult) =>
      "Resultado semántico no válido. Cambia a Línea para ver el archivo."
    (SimplifiedChinese, InvalidSemanticResult) =>
      "语义差异无效，可切至行差异查看完整文件。"
    (TraditionalChinese, InvalidSemanticResult) =>
      "語義差異無效，可切至行差異檢視完整檔案。"
    (Japanese, InvalidSemanticResult) =>
      "セマンティック差分が無効です。全体は行差分で確認してください。"
    (English, WordWrap) => "Word wrap"
    (Spanish, WordWrap) => "Ajuste de línea"
    (SimplifiedChinese, WordWrap) => "自动换行"
    (TraditionalChinese, WordWrap) => "自動換行"
    (Japanese, WordWrap) => "折り返し"
    (English, MarkdownSectionNumber) => "Section"
    (Spanish, MarkdownSectionNumber) => "Sección"
    (SimplifiedChinese, MarkdownSectionNumber) => "章节"
    (TraditionalChinese, MarkdownSectionNumber) => "章節"
    (Japanese, MarkdownSectionNumber) => "セクション"
    (English, PreviousSection) => "Previous section"
    (Spanish, PreviousSection) => "Sección anterior"
    (SimplifiedChinese, PreviousSection) => "上一节"
    (TraditionalChinese, PreviousSection) => "上一節"
    (Japanese, PreviousSection) => "前のセクション"
    (English, NextSection) => "Next section"
    (Spanish, NextSection) => "Siguiente sección"
    (SimplifiedChinese, NextSection) => "下一节"
    (TraditionalChinese, NextSection) => "下一節"
    (Japanese, NextSection) => "次のセクション"
    (English, ChangeNumber) => "Change"
    (Spanish, ChangeNumber) => "Cambio"
    (SimplifiedChinese, ChangeNumber) => "变更"
    (TraditionalChinese, ChangeNumber) => "變更"
    (Japanese, ChangeNumber) => "変更"
  }
}
