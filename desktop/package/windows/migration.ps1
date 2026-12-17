param(
    [Parameter(Mandatory)][string] $Selected,
    [AllowEmptyString()][string] $Registered,
    [Parameter(Mandatory)][string] $Local,
    [Parameter(Mandatory)][string] $ResultFile,
    [AllowEmptyString()][string] $Update
)
$ErrorActionPreference = 'Stop'

function FullPath([string] $path) {
    if ($path -notmatch '^(?:[A-Za-z]:[\\/]|\\\\[^\\]+\\[^\\]+)' -or $path -match '^\\\\[?.]\\') {
        throw "Expected an absolute Windows path: $path"
    }
    $full = [IO.Path]::GetFullPath($path)
    if ($full.TrimEnd('\') -eq [IO.Path]::GetPathRoot($full).TrimEnd('\')) {
        throw 'Choose a dedicated folder below the drive or share root.'
    }
    # Expand real short-name aliases component by component. A literal name
    # containing a tilde is equally valid and keeps its actual spelling.
    if ($full.Contains('~')) {
        $long = [IO.Path]::GetPathRoot($full)
        foreach ($part in $full.Substring($long.Length).Split('\', [StringSplitOptions]::RemoveEmptyEntries)) {
            $name = $part
            if ($part.Contains('~') -and [IO.Directory]::Exists($long)) {
                $entries = [IO.DirectoryInfo]::new($long).GetFileSystemInfos($part)
                if ($entries.Count -eq 1) { $name = $entries[0].Name }
            }
            $long = Join-Path $long $name
        }
        $full = $long
    }
    return $full.TrimEnd('\')
}

function ContainsPath([string] $parent, [string] $child) {
    return $child -eq $parent -or $child.StartsWith("$parent\", [StringComparison]::OrdinalIgnoreCase)
}

function AssertOrdinaryPath([string] $path) {
    # Lexical containment is insufficient when a custom path passes through
    # a junction or symlink.
    for ($dir = [IO.DirectoryInfo]::new($path); $null -ne $dir; $dir = $dir.Parent) {
        if ($dir.Exists -and ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw "Choose a directory outside the link $($dir.FullName)."
        }
    }
}

function LooksInstalled([string] $path) {
    return [IO.File]::Exists("$path\Uninstall.exe") -and (
        [IO.File]::Exists("$path\moonbit365.exe") -or [IO.File]::Exists("$path\seekmoon.exe"))
}

function IsManagedInstall([string] $path) {
    return [IO.File]::Exists("$path\.moonbit365-install") -or [IO.File]::Exists("$path\.proton-install")
}

function TouchesData([string] $program, [string[]] $protected) {
    foreach ($tree in @($program, "$program.proton-next", "$program.proton-previous")) {
        foreach ($data in $protected) {
            if ((ContainsPath $tree $data) -or (ContainsPath $data $tree)) { return $true }
        }
    }
    return $false
}

function AssertClosed {
    # A manual installer for MoonBit365 would otherwise only stop processes
    # bearing the new name. Let both generations flush pending writes.
    $session = [Diagnostics.Process]::GetCurrentProcess().SessionId
    $apps = Get-Process -Name 'seekmoon','moonbit365' -ErrorAction SilentlyContinue |
        Where-Object { $_.SessionId -eq $session }
    foreach ($app in $apps) {
        if (!$app.Path) {
            if ($app.HasExited) { continue }
            throw "Unable to verify the running $($app.Name) process. Close it and retry setup."
        }
        $dir = [IO.Path]::GetDirectoryName($app.Path)
        $ours = $dir -in @($program, $Registered, $state, (Join-Path $Local 'MoonBit365'))
        # A portable copy can have the same profile even from a different path.
        $manifest = Join-Path $dir 'proton-package.json'
        if (!$ours -and [IO.File]::Exists($manifest)) {
            $identity = [IO.File]::ReadAllText($manifest) | ConvertFrom-Json
            $ours = $identity.identifier -eq 'community.moonbit.proton.openseek-desktop'
        }
        if ($ours) { throw "Quit $($app.Path), then run setup again." }
    }
}

function AssertPlainItem($item) {
    if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
        throw "Recover the linked item $($item.FullName) before continuing."
    }
}

function CopyMissing([string] $relative) {
    $source = Get-Item -LiteralPath (Join-Path $previous $relative) -Force
    AssertPlainItem $source
    $dest = Join-Path $state $relative
    if (Test-Path -LiteralPath $dest) {
        $current = Get-Item -LiteralPath $dest -Force
        AssertPlainItem $current
        if ($source -is [IO.DirectoryInfo] -and $current -is [IO.DirectoryInfo]) {
            if ($relative -match '^(workspaces|codex\\worktrees)\\[^\\]+$') { return }
            foreach ($child in $source.GetFileSystemInfos()) {
                CopyMissing (Join-Path $relative $child.Name)
            }
        }
        return
    }
    # Copy the whole recovery set before publishing any file. The originals
    # stay at their old paths, including after a failed copy or interrupted merge.
    if ($source -is [IO.DirectoryInfo]) {
        [IO.Directory]::CreateDirectory((Join-Path $staging $relative)) | Out-Null
        foreach ($child in $source.GetFileSystemInfos()) {
            CopyMissing (Join-Path $relative $child.Name)
        }
    } else {
        $temp = Join-Path $staging $relative
        [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($temp)) | Out-Null
        [IO.File]::Copy($source.FullName, $temp)
    }
}

function PublishRecovered($source, [string] $destination) {
    AssertPlainItem $source
    if ($source -is [IO.DirectoryInfo]) {
        if (![IO.Directory]::Exists($destination) -and ![IO.File]::Exists($destination)) {
            [IO.Directory]::Move($source.FullName, $destination)
        } elseif ([IO.Directory]::Exists($destination)) {
            AssertOrdinaryPath $destination
            foreach ($entry in $source.GetFileSystemInfos()) {
                PublishRecovered $entry (Join-Path $destination $entry.Name)
            }
        }
    } elseif (!(Test-Path -LiteralPath $destination)) {
        [IO.File]::Move($source.FullName, $destination)
    }
}

try {
    $state = FullPath (Join-Path $Local 'SeekMoon')
    $previous = "$state.proton-previous"
    $protected = @($state, $previous, "$state.proton-next")
    if (![string]::IsNullOrWhiteSpace($env:SEEKMOON_STATE_DIR)) {
        $protected += FullPath $env:SEEKMOON_STATE_DIR
    }
    foreach ($data in $protected) { AssertOrdinaryPath $data }
    $program = FullPath $Selected
    if ((ContainsPath $program (FullPath $Local)) -or $program -eq (FullPath (Join-Path $Local 'Programs'))) {
        throw 'Choose a dedicated application folder.'
    }
    $legacy = ''
    if ($Registered) {
        $Registered = FullPath $Registered
        if ((LooksInstalled $Registered) -and !(IsManagedInstall $Registered)) {
            AssertOrdinaryPath $Registered
            $legacy = $Registered
        }
    }
    if (TouchesData $program $protected) {
        $program = FullPath (Join-Path $Local 'Programs\MoonBit365')
    } elseif ($program -eq $legacy) {
        # Legacy installers never recorded a payload inventory or state paths
        # supplied only by launchers. Keep every unknown item at its original
        # absolute path. Future replacements own just this marked program tree.
        $program = Join-Path $program 'MoonBit365'
    }
    if (TouchesData $program $protected) { throw 'Choose an installation outside the desktop data directory.' }
    foreach ($tree in @($program, "$program.proton-previous", "$program.proton-next")) {
        AssertOrdinaryPath $tree
        if ([IO.Directory]::Exists($tree) -and [IO.Directory]::GetFileSystemEntries($tree).Count -gt 0 -and
            !(IsManagedInstall $tree)) {
            throw "Setup cannot replace the existing contents of $tree. Choose an empty directory."
        }
    }
    if ($Update -ne '1') { AssertClosed }
    $marker = Join-Path $state '.moonbit365-recovered-v1'
    $notice = ''
    if ((LooksInstalled $previous) -and ![IO.File]::Exists($marker)) {
        AssertClosed
        AssertOrdinaryPath $state
        AssertOrdinaryPath $previous
        [IO.Directory]::CreateDirectory($state) | Out-Null
        $ready = Join-Path $state '.moonbit365-recovery-pending'
        AssertOrdinaryPath $ready
        if (![IO.Directory]::Exists($ready)) {
            $units = @('auth.json','engine-settings.json','ui-language.json','codex','workspaces',
                'sessions','archived','schedules','cloud-history-cache')
            $used = @($units + 'openseek-desktop.log' | Where-Object { Test-Path -LiteralPath (Join-Path $state $_) }).Count -gt 0
            $names = $units
            if ($used) {
                # Existing accounts (including sign-out) and SQLite/WAL files
                # belong together. Only recover missing ordinary session data.
                $names = @('ui-language.json','engine-settings.json','workspaces','sessions','archived','cloud-history-cache')
                if (!(Test-Path -LiteralPath "$state\schedules")) { $names += 'schedules' }
                if (Test-Path -LiteralPath "$state\codex") {
                    $names += @('codex\sessions','codex\archived_sessions','codex\worktrees')
                } else {
                    $names += 'codex'
                }
                $notice = "Current accounts and settings were kept. Conflicting earlier data is preserved in $previous."
            }
            $temporary = Join-Path $state ('.recovery-' + [Guid]::NewGuid().ToString())
            $staging = Join-Path $temporary 'files'
            [IO.Directory]::CreateDirectory($staging) | Out-Null
            try {
                foreach ($name in $names) {
                    if (Test-Path -LiteralPath (Join-Path $previous $name)) {
                        AssertOrdinaryPath ([IO.Path]::GetDirectoryName((Join-Path $previous $name)))
                        AssertOrdinaryPath ([IO.Path]::GetDirectoryName((Join-Path $state $name)))
                        CopyMissing $name
                    }
                }
                [IO.File]::WriteAllText((Join-Path $temporary 'notice'), $notice)
                [IO.Directory]::Move($temporary, $ready)
            } finally {
                if ([IO.Directory]::Exists($temporary)) { [IO.Directory]::Delete($temporary, $true) }
            }
        }
        $notice = [IO.File]::ReadAllText((Join-Path $ready 'notice'))
        $files = Get-Item -LiteralPath (Join-Path $ready 'files')
        AssertPlainItem $files
        foreach ($item in $files.GetFileSystemInfos()) {
            PublishRecovered $item (Join-Path $state $item.Name)
        }
        [IO.File]::WriteAllText($marker, "Recovered from $previous. $notice")
        [IO.Directory]::Delete($ready, $true)
    }
    [IO.File]::WriteAllText($ResultFile, "[Install]`r`nDirectory=$program`r`nLegacy=$legacy`r`nNotice=$notice`r`n", [Text.Encoding]::Unicode)
} catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    exit 1
}
