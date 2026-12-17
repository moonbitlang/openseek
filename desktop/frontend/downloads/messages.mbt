// Feature-owned UI messages; all built-in languages are exhaustive.

///|
priv enum Message {
  Checking
  NotPublished
  NoTargets
  DownloadVersion(String)
  RenameReinstallNotice
  GitHubReleases
  InstallStep
  SignInStep
  RemoteControlStep
  ListedWhileRunning
}

///|
fn text(locale : @i18n.Locale, message : Message) -> String {
  match (locale, message) {
    (English, Checking) => "Checking the latest release…"
    (Spanish, Checking) => "Buscando la última versión…"
    (SimplifiedChinese, Checking) => "正在获取最新版本…"
    (TraditionalChinese, Checking) => "正在取得最新版本…"
    (Japanese, Checking) => "最新リリースを確認中…"
    (English, NotPublished) =>
      "No packaged build is published on this server yet."
    (Spanish, NotPublished) =>
      "Este servidor todavía no publica ninguna versión empaquetada."
    (SimplifiedChinese, NotPublished) => "此服务器尚未发布安装包。"
    (TraditionalChinese, NotPublished) => "此伺服器尚未發布安裝包。"
    (Japanese, NotPublished) =>
      "このサーバーにはまだパッケージ版が公開されていません。"
    (English, NoTargets) => "No downloads are listed for this release."
    (Spanish, NoTargets) => "Esta versión no incluye descargas."
    (SimplifiedChinese, NoTargets) => "此版本没有可下载的安装包。"
    (TraditionalChinese, NoTargets) => "此版本沒有可下載的安裝包。"
    (Japanese, NoTargets) =>
      "このリリースにはダウンロードがありません。"
    (English, DownloadVersion(version)) => "Download v\{version}"
    (Spanish, DownloadVersion(version)) => "Descargar v\{version}"
    (SimplifiedChinese, DownloadVersion(version)) => "下载 v\{version}"
    (TraditionalChinese, DownloadVersion(version)) => "下載 v\{version}"
    (Japanese, DownloadVersion(version)) => "v\{version} をダウンロード"
    (English, RenameReinstallNotice) =>
      "SeekMoon is now MoonBit 365. Install it separately instead of updating in place."
    (Spanish, RenameReinstallNotice) =>
      "SeekMoon ahora es MoonBit 365. Instálalo aparte en vez de actualizar."
    (SimplifiedChinese, RenameReinstallNotice) =>
      "SeekMoon 已更名为 MoonBit 365，请重新安装（无法原地更新）。"
    (TraditionalChinese, RenameReinstallNotice) =>
      "SeekMoon 已更名為 MoonBit 365，請重新安裝（無法原地更新）。"
    (Japanese, RenameReinstallNotice) =>
      "SeekMoon は MoonBit 365 になりました。上書き更新できないため新規インストールしてください。"
    (English, GitHubReleases) => "All releases on GitHub"
    (Spanish, GitHubReleases) => "Todas las versiones en GitHub"
    (SimplifiedChinese, GitHubReleases) => "在 GitHub 查看全部版本"
    (TraditionalChinese, GitHubReleases) => "在 GitHub 查看全部版本"
    (Japanese, GitHubReleases) => "GitHub ですべてのリリースを見る"
    (English, InstallStep) =>
      "Install MoonBit 365 on the computer you want to use."
    (Spanish, InstallStep) =>
      "Instala MoonBit 365 en el equipo que quieras usar."
    (SimplifiedChinese, InstallStep) =>
      "在要使用的电脑上安装 MoonBit 365。"
    (TraditionalChinese, InstallStep) =>
      "在要使用的電腦上安裝 MoonBit 365。"
    (Japanese, InstallStep) =>
      "使いたいコンピューターに MoonBit 365 をインストールします。"
    (English, SignInStep) =>
      "Open it and sign in with this account under Settings → General."
    (Spanish, SignInStep) =>
      "Ábrelo e inicia sesión con esta cuenta en Configuración → General."
    (SimplifiedChinese, SignInStep) =>
      "打开 MoonBit 365，在「设置 → 通用」中登录此账号。"
    (TraditionalChinese, SignInStep) =>
      "開啟 MoonBit 365，在「設定 → 一般」中登入此帳號。"
    (Japanese, SignInStep) =>
      "MoonBit 365 を開き、「設定 → 一般」でこのアカウントにログインします。"
    (English, RemoteControlStep) =>
      "Turn on Remote control under Settings → Remote."
    (Spanish, RemoteControlStep) =>
      "Activa Control remoto en Configuración → Remoto."
    (SimplifiedChinese, RemoteControlStep) =>
      "在「设置 → 远程」中开启远程控制。"
    (TraditionalChinese, RemoteControlStep) =>
      "在「設定 → 遠端」中開啟遠端控制。"
    (Japanese, RemoteControlStep) =>
      "「設定 → リモート」でリモート操作を有効にします。"
    (English, ListedWhileRunning) =>
      "This computer shows online in Settings → Remote while MoonBit 365 is running."
    (Spanish, ListedWhileRunning) =>
      "Este equipo aparecerá en línea en Ajustes → Remoto mientras MoonBit 365 esté abierto."
    (SimplifiedChinese, ListedWhileRunning) =>
      "只要本机 MoonBit 365 在运行，它就会在「设置 → 远程」显示在线。"
    (TraditionalChinese, ListedWhileRunning) =>
      "只要本機 MoonBit 365 在執行，它就會在「設定 → 遠端」顯示線上。"
    (Japanese, ListedWhileRunning) =>
      "MoonBit 365 の起動中、この PC は「設定 → リモート」にオンライン表示されます。"
  }
}
