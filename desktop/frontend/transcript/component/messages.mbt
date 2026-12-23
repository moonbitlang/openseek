///|
priv enum UiMessage {
  WhatDo
  AnyIdeas
  WhereToStart
  CardSlidesTitle
  CardSlidesPrompt
  CardGame3dTitle
  CardGame3dPrompt
  CardReportTitle
  CardReportPrompt
  CardLearnTitle
  CardLearnPrompt
  JumpLatest
  LoadingOlderHistory
  RecordedSnapshot
  ToolInProgress
  ToolFailed
  ToolSucceeded
  ToolDetails
  SubagentTranscript
  OriginalJson
  ArgumentsLabel
  OutputLabel
  OriginalOutput
  ThinkingLabel
  ThoughtLabel
  SnapshotLabel
  JobId
  CopyJobId
  YouLabel
  AttachedImage
  SentPrefix
  CopyMessage
  CopyUserMessage
  CommittedPrefix
  CopyMarkdown
  CopyAssistantMarkdown
  CompletedPrefix
  ContextCompacted
  SaveRun
  SourceLabel
  FilenameLabel
  ContentLabel
  ChangeLabel
  ChangesLabel
  AssistantLabel
  ContextSummary
  ViewActivity
  ShellFailed
  ShellStopped
  ShellTruncated
  AskWithCurrentSettings
  ArtifactUnavailable
  ArtifactOversized
  ArtifactPreviewUnavailable
  ArtifactRetry
  ExcerptUnavailable
  ExcerptOversized
}

///|
fn ui(locale : @i18n.Locale, message : UiMessage) -> String {
  match (locale, message) {
    (English, SubagentTranscript) => "subagent transcript"
    (Spanish, SubagentTranscript) => "transcripción del subagente"
    (SimplifiedChinese, SubagentTranscript) => "子智能体记录"
    (TraditionalChinese, SubagentTranscript) => "子代理程式記錄"
    (Japanese, SubagentTranscript) => "サブエージェントの履歴"
    (English, LoadingOlderHistory) => "Loading more…"
    (Spanish, LoadingOlderHistory) => "Cargando más mensajes…"
    (SimplifiedChinese, LoadingOlderHistory) => "正在加载更早的消息…"
    (TraditionalChinese, LoadingOlderHistory) =>
      "正在載入較早的訊息…"
    (Japanese, LoadingOlderHistory) =>
      "以前のメッセージを読み込み中…"
    (English, WhatDo) => "What would you like to do?"
    (Spanish, WhatDo) => "¿Qué te gustaría hacer?"
    (SimplifiedChinese, WhatDo) => "想做点什么？"
    (TraditionalChinese, WhatDo) => "想做點什麼？"
    (Japanese, WhatDo) => "何をしましょうか？"
    (English, AnyIdeas) => "Any ideas?"
    (Spanish, AnyIdeas) => "¿Alguna idea?"
    (SimplifiedChinese, AnyIdeas) => "有什么想法？"
    (TraditionalChinese, AnyIdeas) => "有什麼想法？"
    (Japanese, AnyIdeas) => "何かアイデアはありますか？"
    (English, WhereToStart) => "Where to start?"
    (Spanish, WhereToStart) => "¿Por dónde empezar?"
    (SimplifiedChinese, WhereToStart) => "从哪里开始？"
    (TraditionalChinese, WhereToStart) => "從哪裡開始？"
    (Japanese, WhereToStart) => "どこから始める？"
    (English, CardSlidesTitle) => "Create Slides"
    (Spanish, CardSlidesTitle) => "Crear presentación"
    (SimplifiedChinese, CardSlidesTitle) => "制作演示文稿"
    (TraditionalChinese, CardSlidesTitle) => "製作簡報"
    (Japanese, CardSlidesTitle) => "スライド作成"
    (English, CardSlidesPrompt) =>
      "Create a presentation about [topic] for [target audience], around [10] slides, focusing on [key points]"
    (Spanish, CardSlidesPrompt) =>
      "Crea una presentación sobre [tema] para [audiencia objetivo], de unas [10] diapositivas, centrada en [puntos clave]"
    (SimplifiedChinese, CardSlidesPrompt) =>
      "帮我制作一份关于【填写主题】的演示文稿，受众是【目标受众】，约【10】页，重点包含【核心要点】"
    (TraditionalChinese, CardSlidesPrompt) =>
      "幫我製作一份關於【填寫主題】的簡報，受眾是【目標受眾】，約【10】頁，重點包含【核心要點】"
    (Japanese, CardSlidesPrompt) =>
      "【テーマ】についてのプレゼン資料を作成してください。対象は【対象読者】、約【10】枚で、重点は【主なポイント】です"
    (English, CardGame3dTitle) => "Build a 3D Game"
    (Spanish, CardGame3dTitle) => "Crear juego 3D"
    (SimplifiedChinese, CardGame3dTitle) => "制作 3D 游戏"
    (TraditionalChinese, CardGame3dTitle) => "製作 3D 遊戲"
    (Japanese, CardGame3dTitle) => "3D ゲーム作成"
    (English, CardGame3dPrompt) =>
      "Build a 3D game with the theme [game theme] and core gameplay centered on [gameplay mechanics]"
    (Spanish, CardGame3dPrompt) =>
      "Crea un juego 3D con la temática [tema del juego] y cuya jugabilidad principal sea [mecánica de juego]"
    (SimplifiedChinese, CardGame3dPrompt) =>
      "帮我制作一个 3D 游戏，主题是【游戏主题】，主要玩法是【游戏玩法】"
    (TraditionalChinese, CardGame3dPrompt) =>
      "幫我製作一個 3D 遊戲，主題是【遊戲主題】，主要玩法是【遊戲玩法】"
    (Japanese, CardGame3dPrompt) =>
      "テーマは【ゲームのテーマ】、主な遊び方は【ゲームシステム】の 3D ゲームを作ってください"
    (English, CardReportTitle) => "Analyze Spreadsheet"
    (Spanish, CardReportTitle) => "Analizar hoja de cálculo"
    (SimplifiedChinese, CardReportTitle) => "分析报表"
    (TraditionalChinese, CardReportTitle) => "分析報表"
    (Japanese, CardReportTitle) => "レポート分析"
    (English, CardReportPrompt) =>
      "Analyze the attached Excel / CSV file, highlight key insights, and present an interactive chart report"
    (Spanish, CardReportPrompt) =>
      "Analiza el archivo Excel / CSV adjunto, extrae las conclusiones clave y genera un informe con gráficos interactivos"
    (SimplifiedChinese, CardReportPrompt) =>
      "帮我分析附件中的 Excel / CSV 表格，提炼关键洞察并给我一个交互式图表作为汇报"
    (TraditionalChinese, CardReportPrompt) =>
      "幫我分析附件中的 Excel / CSV 表格，提煉關鍵洞察並給我一個互動式圖表作為匯報"
    (Japanese, CardReportPrompt) =>
      "添付の Excel / CSV ファイルを分析し、重要なインサイトをまとめてインタラクティブなグラフで報告してください"
    (English, CardLearnTitle) => "Learn Interactively"
    (Spanish, CardLearnTitle) => "Aprender un tema"
    (SimplifiedChinese, CardLearnTitle) => "学习知识"
    (TraditionalChinese, CardLearnTitle) => "學習知識"
    (Japanese, CardLearnTitle) => "知識を学ぶ"
    (English, CardLearnPrompt) =>
      "Teach me about [topic or concept] using intuitive interactive visuals"
    (Spanish, CardLearnPrompt) =>
      "Enséñame sobre [tema o concepto] mediante contenido visual e interactivo"
    (SimplifiedChinese, CardLearnPrompt) =>
      "用直观的交互式内容教我关于【知识点或主题】的知识"
    (TraditionalChinese, CardLearnPrompt) =>
      "用直觀的互動式內容教我關於【知識點或主題】的知識"
    (Japanese, CardLearnPrompt) =>
      "直感的なインタラクティブコンテンツを使って【学びたいトピック】について教えてください"
    (English, JumpLatest) => "Jump to latest"
    (Spanish, JumpLatest) => "Ir al final"
    (SimplifiedChinese, JumpLatest) => "跳至最新消息"
    (TraditionalChinese, JumpLatest) => "跳至最新訊息"
    (Japanese, JumpLatest) => "最新のメッセージへ移動"
    (English, RecordedSnapshot) => "Recorded snapshot"
    (Spanish, RecordedSnapshot) => "Instantánea registrada"
    (SimplifiedChinese, RecordedSnapshot) => "已记录的快照"
    (TraditionalChinese, RecordedSnapshot) => "已記錄的快照"
    (Japanese, RecordedSnapshot) => "記録済みスナップショット"
    (English, ToolInProgress) => "Tool in progress"
    (Spanish, ToolInProgress) => "Herramienta en ejecución"
    (SimplifiedChinese, ToolInProgress) => "工具正在运行"
    (TraditionalChinese, ToolInProgress) => "工具正在執行"
    (Japanese, ToolInProgress) => "ツールを実行中"
    (English, ToolFailed) => "Tool failed"
    (Spanish, ToolFailed) => "La herramienta falló"
    (SimplifiedChinese, ToolFailed) => "工具运行失败"
    (TraditionalChinese, ToolFailed) => "工具執行失敗"
    (Japanese, ToolFailed) => "ツールの実行に失敗しました"
    (English, ToolSucceeded) => "Tool succeeded"
    (Spanish, ToolSucceeded) => "La herramienta se ejecutó correctamente"
    (SimplifiedChinese, ToolSucceeded) => "工具运行成功"
    (TraditionalChinese, ToolSucceeded) => "工具執行成功"
    (Japanese, ToolSucceeded) => "ツールの実行に成功しました"
    (English, ToolDetails) => "Tool call details"
    (Spanish, ToolDetails) => "Detalles de la llamada a la herramienta"
    (SimplifiedChinese, ToolDetails) => "工具调用详情"
    (TraditionalChinese, ToolDetails) => "工具呼叫詳情"
    (Japanese, ToolDetails) => "ツール呼び出しの詳細"
    (English, OriginalJson) => "Original JSON"
    (Spanish, OriginalJson) => "JSON original"
    (SimplifiedChinese, OriginalJson) => "原始 JSON"
    (TraditionalChinese, OriginalJson) => "原始 JSON"
    (Japanese, OriginalJson) => "元の JSON"
    (English, ArgumentsLabel) => "Arguments"
    (Spanish, ArgumentsLabel) => "Argumentos"
    (SimplifiedChinese, ArgumentsLabel) => "参数"
    (TraditionalChinese, ArgumentsLabel) => "引數"
    (Japanese, ArgumentsLabel) => "引数"
    (English, OutputLabel) => "Output"
    (Spanish, OutputLabel) => "Salida"
    (SimplifiedChinese, OutputLabel) => "输出"
    (TraditionalChinese, OutputLabel) => "輸出"
    (Japanese, OutputLabel) => "出力"
    (English, OriginalOutput) => "Original output"
    (Spanish, OriginalOutput) => "Salida original"
    (SimplifiedChinese, OriginalOutput) => "原始输出"
    (TraditionalChinese, OriginalOutput) => "原始輸出"
    (Japanese, OriginalOutput) => "元の出力"
    (English, ThinkingLabel) => "Thinking…"
    (Spanish, ThinkingLabel) => "Pensando…"
    (SimplifiedChinese, ThinkingLabel) => "正在思考…"
    (TraditionalChinese, ThinkingLabel) => "正在思考…"
    (Japanese, ThinkingLabel) => "思考中…"
    (English, ThoughtLabel) => "Thought"
    (Spanish, ThoughtLabel) => "Razonamiento"
    (SimplifiedChinese, ThoughtLabel) => "思考过程"
    (TraditionalChinese, ThoughtLabel) => "思考過程"
    (Japanese, ThoughtLabel) => "思考過程"
    (English, SnapshotLabel) => "Snapshot"
    (Spanish, SnapshotLabel) => "Instantánea"
    (SimplifiedChinese, SnapshotLabel) => "快照"
    (TraditionalChinese, SnapshotLabel) => "快照"
    (Japanese, SnapshotLabel) => "スナップショット"
    (English, JobId) => "Job ID"
    (Spanish, JobId) => "ID del trabajo"
    (SimplifiedChinese, JobId) => "任务 ID"
    (TraditionalChinese, JobId) => "任務 ID"
    (Japanese, JobId) => "ジョブ ID"
    (English, CopyJobId) => "Copy job ID"
    (Spanish, CopyJobId) => "Copiar ID del trabajo"
    (SimplifiedChinese, CopyJobId) => "复制任务 ID"
    (TraditionalChinese, CopyJobId) => "複製任務 ID"
    (Japanese, CopyJobId) => "ジョブ ID をコピー"
    (English, YouLabel) => "You"
    (Spanish, YouLabel) => "Tú"
    (SimplifiedChinese, YouLabel) => "你"
    (TraditionalChinese, YouLabel) => "你"
    (Japanese, YouLabel) => "あなた"
    (English, AttachedImage) => "Attached image"
    (Spanish, AttachedImage) => "Imagen adjunta"
    (SimplifiedChinese, AttachedImage) => "附加图片"
    (TraditionalChinese, AttachedImage) => "附加圖片"
    (Japanese, AttachedImage) => "添付画像"
    (English, SentPrefix) => "Sent "
    (Spanish, SentPrefix) => "Enviado "
    (SimplifiedChinese, SentPrefix) => "发送于 "
    (TraditionalChinese, SentPrefix) => "傳送於 "
    (Japanese, SentPrefix) => "送信日時："
    (English, CopyMessage) => "Copy message"
    (Spanish, CopyMessage) => "Copiar mensaje"
    (SimplifiedChinese, CopyMessage) => "复制消息"
    (TraditionalChinese, CopyMessage) => "複製訊息"
    (Japanese, CopyMessage) => "メッセージをコピー"
    (English, CopyUserMessage) => "Copy user message"
    (Spanish, CopyUserMessage) => "Copiar mensaje del usuario"
    (SimplifiedChinese, CopyUserMessage) => "复制用户消息"
    (TraditionalChinese, CopyUserMessage) => "複製使用者訊息"
    (Japanese, CopyUserMessage) => "ユーザーメッセージをコピー"
    (English, CommittedPrefix) => "Committed "
    (Spanish, CommittedPrefix) => "Confirmado "
    (SimplifiedChinese, CommittedPrefix) => "记录于 "
    (TraditionalChinese, CommittedPrefix) => "記錄於 "
    (Japanese, CommittedPrefix) => "記録日時："
    (English, CopyMarkdown) => "Copy Markdown"
    (Spanish, CopyMarkdown) => "Copiar Markdown"
    (SimplifiedChinese, CopyMarkdown) => "复制 Markdown"
    (TraditionalChinese, CopyMarkdown) => "複製 Markdown"
    (Japanese, CopyMarkdown) => "Markdown をコピー"
    (English, CopyAssistantMarkdown) => "Copy assistant message as Markdown"
    (Spanish, CopyAssistantMarkdown) =>
      "Copiar mensaje del asistente como Markdown"
    (SimplifiedChinese, CopyAssistantMarkdown) =>
      "以 Markdown 格式复制助手消息"
    (TraditionalChinese, CopyAssistantMarkdown) =>
      "以 Markdown 格式複製助手訊息"
    (Japanese, CopyAssistantMarkdown) =>
      "アシスタントのメッセージを Markdown としてコピー"
    (English, CompletedPrefix) => "Completed "
    (Spanish, CompletedPrefix) => "Completado "
    (SimplifiedChinese, CompletedPrefix) => "完成于 "
    (TraditionalChinese, CompletedPrefix) => "完成於 "
    (Japanese, CompletedPrefix) => "完了日時："
    (English, ContextCompacted) => "Context compacted"
    (Spanish, ContextCompacted) => "Contexto compactado"
    (SimplifiedChinese, ContextCompacted) => "上下文已压缩"
    (TraditionalChinese, ContextCompacted) => "上下文已壓縮"
    (Japanese, ContextCompacted) => "コンテキストを圧縮しました"
    (English, SaveRun) => "Save & run"
    (Spanish, SaveRun) => "Guardar y ejecutar"
    (SimplifiedChinese, SaveRun) => "保存并运行"
    (TraditionalChinese, SaveRun) => "儲存並執行"
    (Japanese, SaveRun) => "保存して実行"
    (English, SourceLabel) => "Source"
    (Spanish, SourceLabel) => "Código fuente"
    (SimplifiedChinese, SourceLabel) => "源码"
    (TraditionalChinese, SourceLabel) => "原始碼"
    (Japanese, SourceLabel) => "ソース"
    (English, FilenameLabel) => "Filename"
    (Spanish, FilenameLabel) => "Nombre de archivo"
    (SimplifiedChinese, FilenameLabel) => "文件名"
    (TraditionalChinese, FilenameLabel) => "檔名"
    (Japanese, FilenameLabel) => "ファイル名"
    (English, ContentLabel) => "Content"
    (Spanish, ContentLabel) => "Contenido"
    (SimplifiedChinese, ContentLabel) => "内容"
    (TraditionalChinese, ContentLabel) => "內容"
    (Japanese, ContentLabel) => "内容"
    (English, ChangeLabel) => "Change"
    (Spanish, ChangeLabel) => "Cambio"
    (SimplifiedChinese, ChangeLabel) => "更改"
    (TraditionalChinese, ChangeLabel) => "更改"
    (Japanese, ChangeLabel) => "変更"
    (English, ChangesLabel) => "Changes"
    (Spanish, ChangesLabel) => "Cambios"
    (SimplifiedChinese, ChangesLabel) => "更改"
    (TraditionalChinese, ChangesLabel) => "更改"
    (Japanese, ChangesLabel) => "変更"
    (English, AssistantLabel) => "Assistant"
    (Spanish, AssistantLabel) => "Asistente"
    (SimplifiedChinese, AssistantLabel) => "助手"
    (TraditionalChinese, AssistantLabel) => "助手"
    (Japanese, AssistantLabel) => "アシスタント"
    (English, ContextSummary) => "Context summary"
    (Spanish, ContextSummary) => "Resumen del contexto"
    (SimplifiedChinese, ContextSummary) => "上下文摘要"
    (TraditionalChinese, ContextSummary) => "上下文摘要"
    (Japanese, ContextSummary) => "コンテキストの要約"
    (English, ViewActivity) => "View activity"
    (Spanish, ViewActivity) => "Ver actividad"
    (SimplifiedChinese, ViewActivity) => "查看活动"
    (TraditionalChinese, ViewActivity) => "檢視活動"
    (Japanese, ViewActivity) => "アクティビティを表示"
    (English, ShellFailed) => "could not run"
    (Spanish, ShellFailed) => "no se pudo ejecutar"
    (SimplifiedChinese, ShellFailed) => "无法运行"
    (TraditionalChinese, ShellFailed) => "無法執行"
    (Japanese, ShellFailed) => "実行できませんでした"
    (English, ShellStopped) => "stopped"
    (Spanish, ShellStopped) => "detenido"
    (SimplifiedChinese, ShellStopped) => "已停止"
    (TraditionalChinese, ShellStopped) => "已停止"
    (Japanese, ShellStopped) => "停止しました"
    (English, ShellTruncated) => "Output truncated"
    (Spanish, ShellTruncated) => "Salida truncada"
    (SimplifiedChinese, ShellTruncated) => "输出已截断"
    (TraditionalChinese, ShellTruncated) => "輸出已截斷"
    (Japanese, ShellTruncated) => "出力は切り詰められました"
    (English, AskWithCurrentSettings) => "Ask with current settings"
    (Spanish, AskWithCurrentSettings) => "Preguntar con estos ajustes"
    (SimplifiedChinese, AskWithCurrentSettings) => "使用当前设置提问"
    (TraditionalChinese, AskWithCurrentSettings) => "帶著目前設定提問"
    (Japanese, AskWithCurrentSettings) => "現在の設定で質問する"
    (English, ArtifactUnavailable) => "Artifact unavailable"
    (Spanish, ArtifactUnavailable) => "Artefacto no disponible"
    (SimplifiedChinese, ArtifactUnavailable) => "交互内容不可用"
    (TraditionalChinese, ArtifactUnavailable) => "互動內容無法使用"
    (Japanese, ArtifactUnavailable) =>
      "インタラクティブコンテンツを利用できません"
    (English, ArtifactOversized) => "File exceeds the 8 MiB preview limit"
    (Spanish, ArtifactOversized) =>
      "El archivo supera el límite de vista previa de 8 MiB"
    (SimplifiedChinese, ArtifactOversized) => "文件超过 8 MiB 预览限制"
    (TraditionalChinese, ArtifactOversized) => "檔案超過 8 MiB 預覽上限"
    (Japanese, ArtifactOversized) =>
      "ファイルが 8 MiB のプレビュー上限を超えています"
    (English, ArtifactPreviewUnavailable) => "Artifact preview unavailable"
    (Spanish, ArtifactPreviewUnavailable) => "Vista previa no disponible"
    (SimplifiedChinese, ArtifactPreviewUnavailable) => "无法预览此文件"
    (TraditionalChinese, ArtifactPreviewUnavailable) => "無法預覽此檔案"
    (Japanese, ArtifactPreviewUnavailable) =>
      "このファイルをプレビューできません"
    (English, ArtifactRetry) => "Retry"
    (Spanish, ArtifactRetry) => "Reintentar"
    (SimplifiedChinese, ArtifactRetry) => "重试"
    (TraditionalChinese, ArtifactRetry) => "重試"
    (Japanese, ArtifactRetry) => "再試行"
    (English, ExcerptUnavailable) => "Excerpt unavailable"
    (Spanish, ExcerptUnavailable) => "Extracto no disponible"
    (SimplifiedChinese, ExcerptUnavailable) => "无法加载摘录"
    (TraditionalChinese, ExcerptUnavailable) => "無法載入摘錄"
    (Japanese, ExcerptUnavailable) => "抜粋を表示できません"
    (English, ExcerptOversized) => "File exceeds the 20 MiB preview limit"
    (Spanish, ExcerptOversized) =>
      "El archivo supera el límite de vista previa de 20 MiB"
    (SimplifiedChinese, ExcerptOversized) => "文件超过 20 MiB 预览限制"
    (TraditionalChinese, ExcerptOversized) => "檔案超過 20 MiB 預覽上限"
    (Japanese, ExcerptOversized) =>
      "ファイルが 20 MiB のプレビュー上限を超えています"
  }
}
