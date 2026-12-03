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
      "SeekMoon is now MoonBit 365. Existing users must install it separately instead of updating in place."
    (Spanish, RenameReinstallNotice) =>
      "SeekMoon ahora es MoonBit 365. Los usuarios anteriores deben instalarlo de nuevo en vez de actualizar."
    (SimplifiedChinese, RenameReinstallNotice) =>
      "SeekMoon 已更名为 MoonBit 365，旧版无法原地更新，请重新下载安装。"
    (TraditionalChinese, RenameReinstallNotice) =>
      "SeekMoon 已更名為 MoonBit 365，舊版無法原地更新，請重新下載安裝。"
    (Japanese, RenameReinstallNotice) =>
      "SeekMoon は MoonBit 365 になりました。旧版からはアプリ内更新できないため、新規インストールしてください。"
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
      "Open it and sign in with this account under Settings → Account."
    (Spanish, SignInStep) =>
      "Ábrelo e inicia sesión con esta cuenta en Configuración → Cuenta."
    (SimplifiedChinese, SignInStep) =>
      "打开 MoonBit 365，在“设置 → 账户”中登录此账户。"
    (TraditionalChinese, SignInStep) =>
      "開啟 MoonBit 365，在「設定 → 帳戶」中登入此帳戶。"
    (Japanese, SignInStep) =>
      "MoonBit 365 を開き、「設定 → アカウント」でこのアカウントにログインします。"
    (English, RemoteControlStep) =>
      "Turn on Remote control under Settings → Connections → Remote access."
    (Spanish, RemoteControlStep) =>
      "Activa Control remoto en Configuración → Conexiones → Acceso remoto."
    (SimplifiedChinese, RemoteControlStep) =>
      "在“设置 → 连接 → 远程访问”中开启远程控制。"
    (TraditionalChinese, RemoteControlStep) =>
      "在「設定 → 連線 → 遠端存取」中開啟遠端控制。"
    (Japanese, RemoteControlStep) =>
      "「設定 → 接続 → リモートアクセス」でリモート操作を有効にします。"
    (English, ListedWhileRunning) =>
      "The computer then appears online under Settings → Device whenever MoonBit 365 is running on it."
    (Spanish, ListedWhileRunning) =>
      "Después, el equipo aparecerá en línea en Configuración → Dispositivo mientras MoonBit 365 esté abierto en él."
    (SimplifiedChinese, ListedWhileRunning) =>
      "之后，只要这台电脑上的 MoonBit 365 正在运行，它就会在“设置 → 设备”中显示为在线。"
    (TraditionalChinese, ListedWhileRunning) =>
      "之後，只要這台電腦上的 MoonBit 365 正在執行，它就會在「設定 → 裝置」中顯示為線上。"
    (Japanese, ListedWhileRunning) =>
      "以降、そのコンピューターで MoonBit 365 が起動している間は「設定 → デバイス」にオンラインとして表示されます。"
  }
}
