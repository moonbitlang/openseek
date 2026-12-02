!define OpenSeekMigrationScript "${__FILEDIR__}\migration.ps1"
Var OpenSeekLegacy

!macro OpenSeekPrepareInstall
  ; Manual reinstalls and updater handoffs share the same migration and swap.
  ; Keep this handle until setup exits, including when a section aborts.
  System::Call 'kernel32::CreateMutexW(p 0, i 0, w "Local\OpenSeek.Desktop.Setup") p .r0 ?e'
  Pop $1
  ${If} $0 == 0
  ${OrIf} $1 == 183
    SetErrorLevel 1
    Abort "Another desktop installer is active, or setup could not reserve the installation."
  ${EndIf}
  InitPluginsDir
  SetOutPath "$PLUGINSDIR"
  File /oname=migration.ps1 "${OpenSeekMigrationScript}"
  ReadRegStr $0 HKCU "Software\community.moonbit.proton.openseek-desktop" "InstallDir"
  nsExec::ExecToStack '"$SYSDIR\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$PLUGINSDIR\migration.ps1" -Selected "$INSTDIR\." -Registered "$0" -Local "$LOCALAPPDATA\." -ResultFile "$PLUGINSDIR\migration.ini" -Update "$ProtonUpdate"'
  Pop $0
  Pop $1
  ${If} $0 != 0
    DetailPrint "$1"
    MessageBox MB_OK|MB_ICONSTOP "Setup could not prepare your desktop data.$\r$\n$1" /SD IDOK
    SetErrorLevel 1
    Abort
  ${EndIf}
  ReadINIStr $0 "$PLUGINSDIR\migration.ini" "Install" "Directory"
  ReadINIStr $OpenSeekLegacy "$PLUGINSDIR\migration.ini" "Install" "Legacy"
  ReadINIStr $1 "$PLUGINSDIR\migration.ini" "Install" "Notice"
  ${If} $1 != ""
    DetailPrint "$1"
    MessageBox MB_OK|MB_ICONINFORMATION "$1" /SD IDOK
  ${EndIf}
  ${If} $0 == ""
    SetErrorLevel 1
    Abort "Missing checked installation directory."
  ${EndIf}
  StrCpy $INSTDIR $0
!macroend

!macro OpenSeekMarkStaging
  ClearErrors
  FileOpen $0 "$INSTDIR.proton-next\.moonbit365-install" w
  IfErrors install_failed
  FileClose $0
!macroend

!macro OpenSeekRetireLegacy
  ; The replacement is already installed. Retire the old registered entry
  ; points without invoking its uninstaller (which deletes the data tree).
  ${If} $OpenSeekLegacy != ""
    Delete "$OpenSeekLegacy\Uninstall.exe"
    Delete "$OpenSeekLegacy\seekmoon.exe"
    Delete "$OpenSeekLegacy\moonbit365.exe"
  ${EndIf}
  Delete "$SMPROGRAMS\SeekMoon.lnk"
!macroend
