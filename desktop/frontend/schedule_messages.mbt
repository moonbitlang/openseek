// Feature-owned UI messages; both locales are exhaustive.

///|
priv enum UiMessage {
  MinutesInteger
  TimeoutInteger
  ScheduleRange
  ScheduleRequired
  SessionUnavailable
  LogTooLarge
  LogNotText
  RunningLabel
  CompletedLabel
  FailedLabel
  StoppedLabel
  TimedOutLabel
  InterruptedLabel
  ScheduledTasks
  RunOn
  NewSchedule
  RefreshLabel
  RunLog
  CloseLog
  AutomaticallyCreate
  EditSchedule
  NameLabel
  WorkingDirectory
  TaskLabel
  ScheduleLabel
  EveryLabel
  OnceIn
  RepeatLabel
  OnceOnly
  IntervalLabel
  DelayLabel
  MinutesLabel
  TimeoutMinutes
  TimeoutLabel
  ModelLabel
  ModelDescription
  ModelPlaceholder
  DetailsSection
  ExecutionSection
  ExecutionTime
  AdvancedSettings
  SchedulesSection
  BackLabel
  NamePlaceholder
  TaskPlaceholder
  SaveRunNow
  SaveSchedule
  CancelLabel
  EmptySchedules
  NoSchedules
  ScheduleHint
  OnceLabel
  NextLabel
  CreditPauseStatus
  CloudSchedulesUnavailable
  PausedStatus
  FinishedStatus
  QueuedLabel
  AutomaticDirectory
  RunNow
  PauseLabel
  ResumeLabel
  EditLabel
  StopRun
  DeleteLabel
  RunHistory
  OpenSession
  ViewLog
  LogLabel
  RecordedFailure
  LogUnreadable
  SkippedPreviousRunActive
  SkippedCapacityFull
  SkippedMissedTime
  SkippedWorkspaceUnavailable
  RefusedForeignOwner
  RefusedMissing
  RefusedUnattachedProject
  RefusedPastTime
  RefusedAlreadyRunning
  RefusedAlreadyQueued
  RefusedStopBeforeDelete
}

///|
fn ui(locale : @i18n.Locale, message : UiMessage) -> String {
  match (locale, message) {
    (English, MinutesInteger) => "Enter a whole number of minutes"
    (Spanish, MinutesInteger) => "Introduce un número entero de minutos"
    (SimplifiedChinese, MinutesInteger) => "请输入整数分钟数"
    (TraditionalChinese, MinutesInteger) => "請輸入整數分鐘數"
    (Japanese, MinutesInteger) => "分数を整数で入力してください"
    (English, TimeoutInteger) => "Enter a whole number for the timeout"
    (Spanish, TimeoutInteger) =>
      "Introduce un número entero para el tiempo de espera"
    (SimplifiedChinese, TimeoutInteger) => "请输入整数超时分钟数"
    (TraditionalChinese, TimeoutInteger) => "請輸入整數逾時分鐘數"
    (Japanese, TimeoutInteger) =>
      "タイムアウトの分数を整数で入力してください"
    (English, ScheduleRange) =>
      "Interval: 1–525600 minutes. Timeout: 1–1440 minutes."
    (Spanish, ScheduleRange) =>
      "Intervalo: 1–525600 minutos. Tiempo de espera: 1–1440 minutos."
    (SimplifiedChinese, ScheduleRange) =>
      "间隔：1–525600 分钟。超时：1–1440 分钟。"
    (TraditionalChinese, ScheduleRange) =>
      "間隔：1–525600 分鐘。逾時：1–1440 分鐘。"
    (Japanese, ScheduleRange) =>
      "間隔：1〜525600 分。タイムアウト：1〜1440 分。"
    (English, ScheduleRequired) => "Enter a name and task"
    (Spanish, ScheduleRequired) => "Introduce un nombre y una tarea"
    (SimplifiedChinese, ScheduleRequired) => "请输入名称和任务"
    (TraditionalChinese, ScheduleRequired) => "請輸入名稱和任務"
    (Japanese, ScheduleRequired) =>
      "名前とタスクを入力してください"
    (English, SessionUnavailable) =>
      "Session unavailable or archived. Check run status and log."
    (Spanish, SessionUnavailable) =>
      "Sesión no disponible o archivada. Consulta el estado y registro."
    (SimplifiedChinese, SessionUnavailable) =>
      "会话未就绪或已归档，请查看状态和日志。"
    (TraditionalChinese, SessionUnavailable) =>
      "會話未就緒或已歸檔，請檢視狀態和日誌。"
    (Japanese, SessionUnavailable) =>
      "セッションが未作成かアーカイブ済みです。状態とログを確認してください。"
    (English, LogTooLarge) =>
      "Log too large to display. Open saved file externally."
    (Spanish, LogTooLarge) =>
      "Registro demasiado grande. Ábrelo con un visor externo."
    (SimplifiedChinese, LogTooLarge) =>
      "日志过大无法显示，请用外部查看器打开。"
    (TraditionalChinese, LogTooLarge) =>
      "日誌過大無法顯示，請用外部檢視器開啟。"
    (Japanese, LogTooLarge) =>
      "ログが大きすぎて表示できません。外部ビューアーで開いてください。"
    (English, LogNotText) => "This log is not a text file"
    (Spanish, LogNotText) => "Este registro no es un archivo de texto"
    (SimplifiedChinese, LogNotText) => "此日志不是文本文件"
    (TraditionalChinese, LogNotText) => "此日誌不是文字檔案"
    (Japanese, LogNotText) =>
      "このログはテキストファイルではありません"
    (English, RunningLabel) => "Running"
    (Spanish, RunningLabel) => "En ejecución"
    (SimplifiedChinese, RunningLabel) => "运行中"
    (TraditionalChinese, RunningLabel) => "執行中"
    (Japanese, RunningLabel) => "実行中"
    (English, CompletedLabel) => "Completed"
    (Spanish, CompletedLabel) => "Completado"
    (SimplifiedChinese, CompletedLabel) => "已完成"
    (TraditionalChinese, CompletedLabel) => "已完成"
    (Japanese, CompletedLabel) => "完了"
    (English, FailedLabel) => "Failed · "
    (Spanish, FailedLabel) => "Falló · "
    (SimplifiedChinese, FailedLabel) => "失败 · "
    (TraditionalChinese, FailedLabel) => "失敗 · "
    (Japanese, FailedLabel) => "失敗 · "
    (English, StoppedLabel) => "Stopped"
    (Spanish, StoppedLabel) => "Detenido"
    (SimplifiedChinese, StoppedLabel) => "已停止"
    (TraditionalChinese, StoppedLabel) => "已停止"
    (Japanese, StoppedLabel) => "停止済み"
    (English, TimedOutLabel) => "Timed out"
    (Spanish, TimedOutLabel) => "Tiempo de espera agotado"
    (SimplifiedChinese, TimedOutLabel) => "已超时"
    (TraditionalChinese, TimedOutLabel) => "已逾時"
    (Japanese, TimedOutLabel) => "タイムアウト"
    (English, InterruptedLabel) => "Interrupted · host stopped; not retried"
    (Spanish, InterruptedLabel) =>
      "Interrumpido · host detenido; no se reintentó"
    (SimplifiedChinese, InterruptedLabel) =>
      "已中断 · 主机已停止，未重试"
    (TraditionalChinese, InterruptedLabel) =>
      "已中斷 · 主機已停止，未重試"
    (Japanese, InterruptedLabel) =>
      "中断済み · ホストが停止したため再試行していません"
    (English, RunOn) => "Run on"
    (Spanish, RunOn) => "Ejecutar en"
    (SimplifiedChinese, RunOn) => "执行位置"
    (TraditionalChinese, RunOn) => "執行位置"
    (Japanese, RunOn) => "実行先"
    (English, ScheduledTasks) => "Scheduled tasks"
    (Spanish, ScheduledTasks) => "Tareas programadas"
    (SimplifiedChinese, ScheduledTasks) => "定时任务"
    (TraditionalChinese, ScheduledTasks) => "定時任務"
    (Japanese, ScheduledTasks) => "スケジュールタスク"
    (English, NewSchedule) => "New schedule"
    (Spanish, NewSchedule) => "Nueva programación"
    (SimplifiedChinese, NewSchedule) => "新建计划"
    (TraditionalChinese, NewSchedule) => "新建計劃"
    (Japanese, NewSchedule) => "新しいスケジュール"
    (English, RefreshLabel) => "Refresh"
    (Spanish, RefreshLabel) => "Actualizar"
    (SimplifiedChinese, RefreshLabel) => "刷新"
    (TraditionalChinese, RefreshLabel) => "重新整理"
    (Japanese, RefreshLabel) => "更新"
    (English, RunLog) => "Run log"
    (Spanish, RunLog) => "Registro de ejecución"
    (SimplifiedChinese, RunLog) => "运行日志"
    (TraditionalChinese, RunLog) => "執行日誌"
    (Japanese, RunLog) => "実行ログ"
    (English, CloseLog) => "Close log"
    (Spanish, CloseLog) => "Cerrar registro"
    (SimplifiedChinese, CloseLog) => "关闭日志"
    (TraditionalChinese, CloseLog) => "關閉日誌"
    (Japanese, CloseLog) => "ログを閉じる"
    (English, AutomaticallyCreate) => "Automatically create"
    (Spanish, AutomaticallyCreate) => "Crear automáticamente"
    (SimplifiedChinese, AutomaticallyCreate) => "自动创建"
    (TraditionalChinese, AutomaticallyCreate) => "自動建立"
    (Japanese, AutomaticallyCreate) => "自動作成"
    (English, EditSchedule) => "Edit schedule"
    (Spanish, EditSchedule) => "Editar programación"
    (SimplifiedChinese, EditSchedule) => "编辑计划"
    (TraditionalChinese, EditSchedule) => "編輯計劃"
    (Japanese, EditSchedule) => "スケジュールを編集"
    (English, NameLabel) => "Name"
    (Spanish, NameLabel) => "Nombre"
    (SimplifiedChinese, NameLabel) => "名称"
    (TraditionalChinese, NameLabel) => "名稱"
    (Japanese, NameLabel) => "名前"
    (English, WorkingDirectory) => "Working directory"
    (Spanish, WorkingDirectory) => "Directorio de trabajo"
    (SimplifiedChinese, WorkingDirectory) => "工作目录"
    (TraditionalChinese, WorkingDirectory) => "工作目錄"
    (Japanese, WorkingDirectory) => "作業ディレクトリ"
    (English, TaskLabel) => "Task"
    (Spanish, TaskLabel) => "Tarea"
    (SimplifiedChinese, TaskLabel) => "任务"
    (TraditionalChinese, TaskLabel) => "任務"
    (Japanese, TaskLabel) => "タスク"
    (English, ScheduleLabel) => "Schedule"
    (Spanish, ScheduleLabel) => "Programación"
    (SimplifiedChinese, ScheduleLabel) => "计划"
    (TraditionalChinese, ScheduleLabel) => "計劃"
    (Japanese, ScheduleLabel) => "スケジュール"
    (English, EveryLabel) => "Every"
    (Spanish, EveryLabel) => "Cada"
    (SimplifiedChinese, EveryLabel) => "每隔"
    (TraditionalChinese, EveryLabel) => "每隔"
    (Japanese, EveryLabel) => "定期実行"
    (English, OnceIn) => "Once, in"
    (Spanish, OnceIn) => "Una vez, en"
    (SimplifiedChinese, OnceIn) => "延迟执行一次"
    (TraditionalChinese, OnceIn) => "延遲執行一次"
    (Japanese, OnceIn) => "指定時間後に一度実行"
    (English, RepeatLabel) => "Repeat"
    (Spanish, RepeatLabel) => "Repetir"
    (SimplifiedChinese, RepeatLabel) => "重复执行"
    (TraditionalChinese, RepeatLabel) => "重複執行"
    (Japanese, RepeatLabel) => "繰り返し"
    (English, OnceOnly) => "Once"
    (Spanish, OnceOnly) => "Una vez"
    (SimplifiedChinese, OnceOnly) => "仅执行一次"
    (TraditionalChinese, OnceOnly) => "僅執行一次"
    (Japanese, OnceOnly) => "1 回のみ"
    (English, IntervalLabel) => "Interval"
    (Spanish, IntervalLabel) => "Intervalo"
    (SimplifiedChinese, IntervalLabel) => "执行间隔"
    (TraditionalChinese, IntervalLabel) => "執行間隔"
    (Japanese, IntervalLabel) => "実行間隔"
    (English, DelayLabel) => "Delay"
    (Spanish, DelayLabel) => "Retraso"
    (SimplifiedChinese, DelayLabel) => "延迟时间"
    (TraditionalChinese, DelayLabel) => "延遲時間"
    (Japanese, DelayLabel) => "実行までの時間"
    (English, MinutesLabel) => "Minutes"
    (Spanish, MinutesLabel) => "Minutos"
    (SimplifiedChinese, MinutesLabel) => "分钟"
    (TraditionalChinese, MinutesLabel) => "分鐘"
    (Japanese, MinutesLabel) => "分"
    (English, TimeoutMinutes) => "Timeout (minutes)"
    (Spanish, TimeoutMinutes) => "Tiempo de espera (minutos)"
    (SimplifiedChinese, TimeoutMinutes) => "超时时间（分钟）"
    (TraditionalChinese, TimeoutMinutes) => "逾時時間（分鐘）"
    (Japanese, TimeoutMinutes) => "タイムアウト（分）"
    (English, TimeoutLabel) => "Timeout"
    (Spanish, TimeoutLabel) => "Tiempo límite"
    (SimplifiedChinese, TimeoutLabel) => "超时"
    (TraditionalChinese, TimeoutLabel) => "逾時"
    (Japanese, TimeoutLabel) => "タイムアウト"
    (English, ModelLabel) => "Model"
    (Spanish, ModelLabel) => "Modelo"
    (SimplifiedChinese, ModelLabel) => "模型"
    (TraditionalChinese, ModelLabel) => "模型"
    (Japanese, ModelLabel) => "モデル"
    (English, ModelDescription) => "Leave blank to use the host default."
    (Spanish, ModelDescription) =>
      "Déjalo vacío para usar el predeterminado del host."
    (SimplifiedChinese, ModelDescription) =>
      "留空以使用主机默认模型。"
    (TraditionalChinese, ModelDescription) =>
      "留空以使用主機預設模型。"
    (Japanese, ModelDescription) =>
      "空欄にするとホストの既定値を使用します。"
    (English, ModelPlaceholder) => "Host default"
    (Spanish, ModelPlaceholder) => "Predeterminado del host"
    (SimplifiedChinese, ModelPlaceholder) => "主机默认"
    (TraditionalChinese, ModelPlaceholder) => "主機預設"
    (Japanese, ModelPlaceholder) => "ホスト既定値"
    (English, DetailsSection) => "Details"
    (Spanish, DetailsSection) => "Detalles"
    (SimplifiedChinese, DetailsSection) => "基本信息"
    (TraditionalChinese, DetailsSection) => "基本資訊"
    (Japanese, DetailsSection) => "基本設定"
    (English, ExecutionSection) => "Schedule & limits"
    (Spanish, ExecutionSection) => "Programación y límites"
    (SimplifiedChinese, ExecutionSection) => "计划与限制"
    (TraditionalChinese, ExecutionSection) => "計劃與限制"
    (Japanese, ExecutionSection) => "スケジュールと制限"
    (English, ExecutionTime) => "Timing"
    (Spanish, ExecutionTime) => "Cuándo ejecutar"
    (SimplifiedChinese, ExecutionTime) => "执行时间"
    (TraditionalChinese, ExecutionTime) => "執行時間"
    (Japanese, ExecutionTime) => "実行タイミング"
    (English, AdvancedSettings) => "Advanced settings"
    (Spanish, AdvancedSettings) => "Ajustes avanzados"
    (SimplifiedChinese, AdvancedSettings) => "高级设置"
    (TraditionalChinese, AdvancedSettings) => "進階設定"
    (Japanese, AdvancedSettings) => "詳細設定"
    (English, SchedulesSection) => "Schedules"
    (Spanish, SchedulesSection) => "Programaciones"
    (SimplifiedChinese, SchedulesSection) => "定时计划"
    (TraditionalChinese, SchedulesSection) => "定時計劃"
    (Japanese, SchedulesSection) => "スケジュール"
    (English, BackLabel) => "Back"
    (Spanish, BackLabel) => "Volver"
    (SimplifiedChinese, BackLabel) => "返回"
    (TraditionalChinese, BackLabel) => "返回"
    (Japanese, BackLabel) => "戻る"
    (English, NamePlaceholder) => "e.g. Daily repository check"
    (Spanish, NamePlaceholder) => "p. ej., Revisión diaria del repositorio"
    (SimplifiedChinese, NamePlaceholder) => "例如：每日仓库检查"
    (TraditionalChinese, NamePlaceholder) => "例如：每日儲存庫檢查"
    (Japanese, NamePlaceholder) => "例：毎日のリポジトリ確認"
    (English, TaskPlaceholder) =>
      "Describe what the agent should do when this schedule runs…"
    (Spanish, TaskPlaceholder) =>
      "Describe qué debe hacer el agente al ejecutarse…"
    (SimplifiedChinese, TaskPlaceholder) =>
      "描述计划触发时智能体需要执行的任务…"
    (TraditionalChinese, TaskPlaceholder) =>
      "描述計劃觸發時智能體需要執行的任務…"
    (Japanese, TaskPlaceholder) =>
      "スケジュール実行時にエージェントが行う作業を入力…"
    (English, SaveRunNow) => "Save and run now"
    (Spanish, SaveRunNow) => "Guardar y ejecutar ahora"
    (SimplifiedChinese, SaveRunNow) => "保存并立即运行"
    (TraditionalChinese, SaveRunNow) => "儲存並立即執行"
    (Japanese, SaveRunNow) => "保存して今すぐ実行"
    (English, SaveSchedule) => "Save schedule"
    (Spanish, SaveSchedule) => "Guardar programación"
    (SimplifiedChinese, SaveSchedule) => "保存计划"
    (TraditionalChinese, SaveSchedule) => "儲存計劃"
    (Japanese, SaveSchedule) => "スケジュールを保存"
    (English, CancelLabel) => "Cancel"
    (Spanish, CancelLabel) => "Cancelar"
    (SimplifiedChinese, CancelLabel) => "取消"
    (TraditionalChinese, CancelLabel) => "取消"
    (Japanese, CancelLabel) => "キャンセル"
    (English, NoSchedules) => "No schedules yet"
    (Spanish, NoSchedules) => "Aún no hay programaciones"
    (SimplifiedChinese, NoSchedules) => "还没有定时计划"
    (TraditionalChinese, NoSchedules) => "還沒有定時計劃"
    (Japanese, NoSchedules) => "スケジュールはまだありません"
    (English, ScheduleHint) =>
      "Run a task once after a delay or repeat it at a regular interval."
    (Spanish, ScheduleHint) =>
      "Ejecuta una tarea una sola vez o a intervalos regulares."
    (SimplifiedChinese, ScheduleHint) =>
      "可以让任务定期执行，或只执行一次。"
    (TraditionalChinese, ScheduleHint) =>
      "可以讓任務定期執行，或只執行一次。"
    (Japanese, ScheduleHint) =>
      "タスクを定期的に、または一度だけ実行できます。"
    (English, EmptySchedules) =>
      "No schedules yet. Create one to run tasks later or on a schedule."
    (Spanish, EmptySchedules) =>
      "Sin programaciones. Crea una para ejecutar tareas luego o periódicamente."
    (SimplifiedChinese, EmptySchedules) =>
      "尚无定时计划，可创建定时或周期任务。"
    (TraditionalChinese, EmptySchedules) =>
      "尚無定時計劃，可建立定時或週期任務。"
    (Japanese, EmptySchedules) =>
      "スケジュールがありません。タスクを後で、または定期実行できます。"
    (English, OnceLabel) => "Once · "
    (Spanish, OnceLabel) => "Una vez · "
    (SimplifiedChinese, OnceLabel) => "一次 · "
    (TraditionalChinese, OnceLabel) => "一次 · "
    (Japanese, OnceLabel) => "一度 · "
    (English, NextLabel) => "Next: "
    (Spanish, NextLabel) => "Próxima: "
    (SimplifiedChinese, NextLabel) => "下次："
    (TraditionalChinese, NextLabel) => "下次："
    (Japanese, NextLabel) => "次回："
    (English, CloudSchedulesUnavailable) =>
      "Cloud scheduling is temporarily unavailable."
    (SimplifiedChinese, CloudSchedulesUnavailable) =>
      "云端定时任务暂不可用。"
    (TraditionalChinese, CloudSchedulesUnavailable) =>
      "雲端排程任務暫時無法使用。"
    (Spanish, CloudSchedulesUnavailable) =>
      "La programación de tareas en la nube no está disponible temporalmente."
    (Japanese, CloudSchedulesUnavailable) =>
      "クラウドのスケジュール機能は一時的に利用できません。"
    (English, CreditPauseStatus) => "Paused · Insufficient credits"
    (Spanish, CreditPauseStatus) => "En pausa · Saldo insuficiente"
    (SimplifiedChinese, CreditPauseStatus) => "已暂停 · 额度不足"
    (TraditionalChinese, CreditPauseStatus) => "已暫停 · 額度不足"
    (Japanese, CreditPauseStatus) => "一時停止中 · 残高不足"
    (English, PausedStatus) => "Paused"
    (Spanish, PausedStatus) => "En pausa"
    (SimplifiedChinese, PausedStatus) => "已暂停"
    (TraditionalChinese, PausedStatus) => "已暫停"
    (Japanese, PausedStatus) => "一時停止中"
    (English, FinishedStatus) => "Finished"
    (Spanish, FinishedStatus) => "Finalizado"
    (SimplifiedChinese, FinishedStatus) => "已结束"
    (TraditionalChinese, FinishedStatus) => "已結束"
    (Japanese, FinishedStatus) => "終了"
    (English, QueuedLabel) => "Queued"
    (Spanish, QueuedLabel) => "En cola"
    (SimplifiedChinese, QueuedLabel) => "已排队"
    (TraditionalChinese, QueuedLabel) => "已排隊"
    (Japanese, QueuedLabel) => "待機中"
    (English, AutomaticDirectory) => "Automatically created working directory"
    (Spanish, AutomaticDirectory) =>
      "Directorio de trabajo creado automáticamente"
    (SimplifiedChinese, AutomaticDirectory) => "自动创建的工作目录"
    (TraditionalChinese, AutomaticDirectory) => "自動建立的工作目錄"
    (Japanese, AutomaticDirectory) =>
      "自動作成された作業ディレクトリ"
    (English, RunNow) => "Run now"
    (Spanish, RunNow) => "Ejecutar ahora"
    (SimplifiedChinese, RunNow) => "立即运行"
    (TraditionalChinese, RunNow) => "立即執行"
    (Japanese, RunNow) => "今すぐ実行"
    (English, PauseLabel) => "Pause"
    (Spanish, PauseLabel) => "Pausar"
    (SimplifiedChinese, PauseLabel) => "暂停"
    (TraditionalChinese, PauseLabel) => "暫停"
    (Japanese, PauseLabel) => "一時停止"
    (English, ResumeLabel) => "Resume"
    (Spanish, ResumeLabel) => "Reanudar"
    (SimplifiedChinese, ResumeLabel) => "继续"
    (TraditionalChinese, ResumeLabel) => "繼續"
    (Japanese, ResumeLabel) => "再開"
    (English, EditLabel) => "Edit"
    (Spanish, EditLabel) => "Editar"
    (SimplifiedChinese, EditLabel) => "编辑"
    (TraditionalChinese, EditLabel) => "編輯"
    (Japanese, EditLabel) => "編集"
    (English, StopRun) => "Stop run"
    (Spanish, StopRun) => "Detener ejecución"
    (SimplifiedChinese, StopRun) => "停止运行"
    (TraditionalChinese, StopRun) => "停止執行"
    (Japanese, StopRun) => "実行を停止"
    (English, DeleteLabel) => "Delete"
    (Spanish, DeleteLabel) => "Eliminar"
    (SimplifiedChinese, DeleteLabel) => "删除"
    (TraditionalChinese, DeleteLabel) => "刪除"
    (Japanese, DeleteLabel) => "削除"
    (English, RunHistory) => "Run history"
    (Spanish, RunHistory) => "Historial de ejecuciones"
    (SimplifiedChinese, RunHistory) => "运行历史"
    (TraditionalChinese, RunHistory) => "執行歷史"
    (Japanese, RunHistory) => "実行履歴"
    (English, OpenSession) => "Open session"
    (Spanish, OpenSession) => "Abrir sesión"
    (SimplifiedChinese, OpenSession) => "打开会话"
    (TraditionalChinese, OpenSession) => "開啟會話"
    (Japanese, OpenSession) => "セッションを開く"
    (English, ViewLog) => "View log"
    (Spanish, ViewLog) => "Ver registro"
    (SimplifiedChinese, ViewLog) => "查看日志"
    (TraditionalChinese, ViewLog) => "檢視日誌"
    (Japanese, ViewLog) => "ログを表示"
    (English, LogLabel) => "Log: "
    (Spanish, LogLabel) => "Registro: "
    (SimplifiedChinese, LogLabel) => "日志："
    (TraditionalChinese, LogLabel) => "日誌："
    (Japanese, LogLabel) => "ログ："
    (English, RecordedFailure) => "Recorded failure:"
    (Spanish, RecordedFailure) => "Fallo registrado:"
    (SimplifiedChinese, RecordedFailure) => "已记录的失败："
    (TraditionalChinese, RecordedFailure) => "已記錄的失敗："
    (Japanese, RecordedFailure) => "記録されたエラー："
    (English, LogUnreadable) => "Log could not be read:"
    (Spanish, LogUnreadable) => "No se pudo leer el registro:"
    (SimplifiedChinese, LogUnreadable) => "无法读取日志："
    (TraditionalChinese, LogUnreadable) => "無法讀取日誌："
    (Japanese, LogUnreadable) => "ログを読み取れませんでした："
    (English, SkippedPreviousRunActive) =>
      "Skipped: the previous run was still active"
    (Spanish, SkippedPreviousRunActive) =>
      "Omitido: la ejecución anterior seguía activa"
    (SimplifiedChinese, SkippedPreviousRunActive) =>
      "已跳过：上一次运行仍在进行"
    (TraditionalChinese, SkippedPreviousRunActive) =>
      "已略過：上一次執行仍在進行"
    (Japanese, SkippedPreviousRunActive) =>
      "スキップ：前回の実行がまだ終わっていませんでした"
    (English, SkippedCapacityFull) => "Skipped: all execution slots were busy"
    (Spanish, SkippedCapacityFull) =>
      "Omitido: todas las ranuras de ejecución estaban ocupadas"
    (SimplifiedChinese, SkippedCapacityFull) =>
      "已跳过：所有执行槽位都在使用中"
    (TraditionalChinese, SkippedCapacityFull) =>
      "已略過：所有執行槽位都在使用中"
    (Japanese, SkippedCapacityFull) =>
      "スキップ：すべての実行枠が使用中でした"
    (English, SkippedMissedTime) =>
      "Skipped: the host missed the scheduled time"
    (Spanish, SkippedMissedTime) =>
      "Omitido: el host no llegó a la hora programada"
    (SimplifiedChinese, SkippedMissedTime) =>
      "已跳过：主机错过了计划时间"
    (TraditionalChinese, SkippedMissedTime) =>
      "已略過：主機錯過了計劃時間"
    (Japanese, SkippedMissedTime) =>
      "スキップ：ホストが予定時刻に間に合いませんでした"
    (English, SkippedWorkspaceUnavailable) =>
      "Skipped · Working directory unavailable"
    (Spanish, SkippedWorkspaceUnavailable) =>
      "Omitido · Directorio de trabajo no disponible"
    (SimplifiedChinese, SkippedWorkspaceUnavailable) =>
      "已跳过 · 工作目录不可用"
    (TraditionalChinese, SkippedWorkspaceUnavailable) =>
      "已略過 · 工作目錄無法使用"
    (Japanese, SkippedWorkspaceUnavailable) =>
      "スキップ · 作業ディレクトリが利用できません"
    (English, RefusedForeignOwner) =>
      "Managed by another open MoonBit 365 window on this computer; edit there"
    (Spanish, RefusedForeignOwner) =>
      "Gestionado por otra ventana de MoonBit 365 abierta aquí; edítalo allí"
    (SimplifiedChinese, RefusedForeignOwner) =>
      "由本机另一个打开的 MoonBit 365 窗口运行，请在那里修改"
    (TraditionalChinese, RefusedForeignOwner) =>
      "由本機另一個開啟的 MoonBit 365 視窗執行，請在那裡修改"
    (Japanese, RefusedForeignOwner) =>
      "この PC の別の MoonBit 365 ウィンドウが管理中です。そちらで編集してください"
    (English, RefusedMissing) => "This schedule no longer exists"
    (Spanish, RefusedMissing) => "Esta programación ya no existe"
    (SimplifiedChinese, RefusedMissing) => "此计划已不存在"
    (TraditionalChinese, RefusedMissing) => "此計劃已不存在"
    (Japanese, RefusedMissing) =>
      "このスケジュールはもう存在しません"
    (English, RefusedUnattachedProject) =>
      "Choose an attached project for this schedule"
    (Spanish, RefusedUnattachedProject) =>
      "Elige un proyecto adjunto para esta programación"
    (SimplifiedChinese, RefusedUnattachedProject) =>
      "请为此计划选择一个已添加的项目"
    (TraditionalChinese, RefusedUnattachedProject) =>
      "請為此計劃選擇一個已加入的專案"
    (Japanese, RefusedUnattachedProject) =>
      "このスケジュールには追加済みのプロジェクトを選んでください"
    (English, RefusedPastTime) =>
      "The scheduled time has passed. Choose a time in the future."
    (Spanish, RefusedPastTime) =>
      "La hora programada ya pasó. Elige una hora futura."
    (SimplifiedChinese, RefusedPastTime) =>
      "计划时间已过，请选择将来的时间。"
    (TraditionalChinese, RefusedPastTime) =>
      "計劃時間已過，請選擇未來的時間。"
    (Japanese, RefusedPastTime) =>
      "予定時刻は過ぎています。これから先の時刻を選んでください。"
    (English, RefusedAlreadyRunning) => "This schedule is already running"
    (Spanish, RefusedAlreadyRunning) =>
      "Esta programación ya se está ejecutando"
    (SimplifiedChinese, RefusedAlreadyRunning) => "此计划正在运行"
    (TraditionalChinese, RefusedAlreadyRunning) => "此計劃正在執行"
    (Japanese, RefusedAlreadyRunning) =>
      "このスケジュールはすでに実行中です"
    (English, RefusedAlreadyQueued) => "This schedule is already queued to run"
    (Spanish, RefusedAlreadyQueued) =>
      "Esta programación ya está en cola para ejecutarse"
    (SimplifiedChinese, RefusedAlreadyQueued) =>
      "此计划已在排队等待运行"
    (TraditionalChinese, RefusedAlreadyQueued) =>
      "此計劃已在排隊等待執行"
    (Japanese, RefusedAlreadyQueued) =>
      "このスケジュールはすでに実行待ちです"
    (English, RefusedStopBeforeDelete) =>
      "Stop this run before deleting its schedule"
    (Spanish, RefusedStopBeforeDelete) =>
      "Detén esta ejecución antes de eliminar su programación"
    (SimplifiedChinese, RefusedStopBeforeDelete) =>
      "请先停止本次运行，再删除其计划"
    (TraditionalChinese, RefusedStopBeforeDelete) =>
      "請先停止本次執行，再刪除其計劃"
    (Japanese, RefusedStopBeforeDelete) =>
      "スケジュールを削除する前に、この実行を停止してください"
  }
}

///|
/// What the page says about a schedule occurrence that did not launch.
fn schedule_skip_text(
  locale : @i18n.Locale,
  skip : @protocol.ScheduleSkip,
) -> String {
  ui(
    locale,
    match skip {
      PreviousRunActive => SkippedPreviousRunActive
      CapacityFull => SkippedCapacityFull
      MissedTime => SkippedMissedTime
      WorkspaceUnavailable => SkippedWorkspaceUnavailable
    },
  )
}

///|
/// What the page says when the host declines a schedule change.
fn schedule_refusal_text(
  locale : @i18n.Locale,
  refusal : @protocol.ScheduleRefusal,
) -> String {
  ui(
    locale,
    match refusal {
      ForeignOwner => RefusedForeignOwner
      Missing => RefusedMissing
      UnattachedProject => RefusedUnattachedProject
      PastTime => RefusedPastTime
      AlreadyRunning => RefusedAlreadyRunning
      AlreadyQueued => RefusedAlreadyQueued
      StopBeforeDelete => RefusedStopBeforeDelete
    },
  )
}

///|
/// A repeating interval in the largest whole unit that fits it: "Every day",
/// not "Every 1440 min".
fn schedule_interval_text(locale : @i18n.Locale, minutes : Int32) -> String {
  let week = 7 * 24 * 60
  let day = 24 * 60
  if minutes % week == 0 {
    let n = minutes / week
    match (locale, n) {
      (English, 1) => "Every week"
      (English, _) => "Every \{n} weeks"
      (Spanish, 1) => "Cada semana"
      (Spanish, _) => "Cada \{n} semanas"
      (SimplifiedChinese, 1) => "每周"
      (SimplifiedChinese, _) => "每 \{n} 周"
      (TraditionalChinese, 1) => "每週"
      (TraditionalChinese, _) => "每 \{n} 週"
      (Japanese, 1) => "毎週"
      (Japanese, _) => "\{n} 週間ごと"
    }
  } else if minutes % day == 0 {
    let n = minutes / day
    match (locale, n) {
      (English, 1) => "Every day"
      (English, _) => "Every \{n} days"
      (Spanish, 1) => "Cada día"
      (Spanish, _) => "Cada \{n} días"
      (SimplifiedChinese, 1) => "每天"
      (SimplifiedChinese, _) => "每 \{n} 天"
      (TraditionalChinese, 1) => "每天"
      (TraditionalChinese, _) => "每 \{n} 天"
      (Japanese, 1) => "毎日"
      (Japanese, _) => "\{n} 日ごと"
    }
  } else if minutes % 60 == 0 {
    let n = minutes / 60
    match (locale, n) {
      (English, 1) => "Every hour"
      (English, _) => "Every \{n} hours"
      (Spanish, 1) => "Cada hora"
      (Spanish, _) => "Cada \{n} horas"
      (SimplifiedChinese, 1) => "每小时"
      (SimplifiedChinese, _) => "每 \{n} 小时"
      (TraditionalChinese, 1) => "每小時"
      (TraditionalChinese, _) => "每 \{n} 小時"
      (Japanese, 1) => "1 時間ごと"
      (Japanese, _) => "\{n} 時間ごと"
    }
  } else {
    match locale {
      English => "Every \{minutes} min"
      Spanish => "Cada \{minutes} min"
      SimplifiedChinese => "每 \{minutes} 分钟"
      TraditionalChinese => "每 \{minutes} 分鐘"
      Japanese => "\{minutes} 分ごと"
    }
  }
}

///|
/// The question a schedule card asks before deleting it. The host keeps the
/// schedule's run history and working folder.
fn schedule_delete_question(locale : @i18n.Locale, name : String) -> String {
  match locale {
    English =>
      "Delete “\{name}”? Its run history and working folder are kept."
    Spanish =>
      "¿Eliminar «\{name}»? Se conservan su historial de ejecuciones y su carpeta de trabajo."
    SimplifiedChinese =>
      "删除“\{name}”？其运行记录和工作目录会保留。"
    TraditionalChinese =>
      "刪除「\{name}」？其執行記錄和工作目錄會保留。"
    Japanese =>
      "「\{name}」を削除しますか？実行履歴と作業ディレクトリは残ります。"
  }
}

///|
fn schedules_count_text(locale : @i18n.Locale, count : Int32) -> String {
  match (locale, count) {
    (English, 1) => "1 schedule"
    (English, _) => "\{count} schedules"
    (Spanish, 1) => "1 programación"
    (Spanish, _) => "\{count} programaciones"
    (SimplifiedChinese, _) => "\{count} 个计划"
    (TraditionalChinese, _) => "\{count} 個計劃"
    (Japanese, _) => "\{count} 件のスケジュール"
  }
}

///|
fn schedules_running_count_text(locale : @i18n.Locale, count : Int32) -> String {
  match locale {
    English => "\{count} running"
    Spanish => "\{count} en ejecución"
    SimplifiedChinese => "\{count} 个运行中"
    TraditionalChinese => "\{count} 個執行中"
    Japanese => "\{count} 件実行中"
  }
}
