# Per-user updater for the throb/rustyfiles fork. Windows PowerShell 5.1 or newer.
[CmdletBinding()]
param([switch]$Register, [switch]$Rollback, [switch]$CheckOnly)
$ErrorActionPreference = 'Stop'
$root = Join-Path $env:LOCALAPPDATA 'RustyFilesWeekly'
$dest = Join-Path $env:LOCALAPPDATA 'Programs\rustyfiles'
$script = Join-Path $root 'Install-Windows.ps1'
$state = Join-Path $root 'current.txt'
$files = 'rustyfiles.exe','directlook.exe','rustyfiles_dialog.dll','rustyfiles-shellguard.exe','rustyfiles-launcher.exe','rustyfiles-elevated.exe','LICENSE'
New-Item -ItemType Directory -Force -Path $root | Out-Null
if ($Register) {
    if ($PSCommandPath -ne $script) { Copy-Item -LiteralPath $PSCommandPath -Destination $script -Force }
    $exe = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
    $action = New-ScheduledTaskAction -Execute $exe -Argument ('-NoProfile -NonInteractive -WindowStyle Hidden -File "' + $script + '"')
    $trigger = New-ScheduledTaskTrigger -Weekly -DaysOfWeek Sunday -At '05:15'
    $trigger.Repetition = (New-ScheduledTaskTrigger -Once -At '05:15' -RepetitionInterval (New-TimeSpan -Days 1) -RepetitionDuration (New-TimeSpan -Days 6 -Hours 1)).Repetition
    $settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -RestartCount 3 -RestartInterval (New-TimeSpan -Hours 3) -ExecutionTimeLimit (New-TimeSpan -Minutes 45)
    $user = [Security.Principal.WindowsIdentity]::GetCurrent().Name
    $principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Limited
    Register-ScheduledTask -TaskName 'RustyFiles Weekly' -Principal $principal -Action $action -Trigger $trigger -Settings $settings -Force | Out-Null
    return
}

function Write-WeeklyLog($message) {
    $line = "$(Get-Date -Format o) $message"
    Add-Content -LiteralPath "$root\update.log" -Value $line
    Write-Output $line
}

function Install-WeeklyFiles($source, $tag) {
    # Never terminate a running file manager, shell guard or preview. Open handles
    # may keep using the old files until the next application start.
    if (Get-Process rustyfiles,directlook -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne 0 -and $_.Path -like "$dest\*" }) {
        throw "Open window. Install deferred."
    }
    $backup = Join-Path $root ("backup-" + [DateTime]::UtcNow.Ticks)
    New-Item -ItemType Directory -Path $backup | Out-Null
    New-Item -ItemType Directory -Force -Path $dest | Out-Null
    $present = @()
    foreach ($f in $files) {
        if (Test-Path -LiteralPath "$dest\$f") {
            $present += $f
        }
    }
    if (Test-Path $state) { Copy-Item -LiteralPath $state -Destination "$backup\current.txt" }
    $changed = @()
    try {
        foreach ($f in $files) {
            if (Test-Path -LiteralPath "$source\$f") {
                $tmp = "$dest\$f.$([guid]::NewGuid()).new"
                Copy-Item -LiteralPath "$source\$f" -Destination $tmp
                if (Test-Path -LiteralPath "$dest\$f") {
                    [IO.File]::Replace($tmp, "$dest\$f", "$backup\$f")
                } else { [IO.File]::Move($tmp,"$dest\$f") }
                $changed += $f
                if ((Get-FileHash -LiteralPath "$dest\$f").Hash -ne (Get-FileHash -LiteralPath "$source\$f").Hash) { throw "Verification failed for $f" }
            } elseif ($Rollback -and $present -contains $f) {
                [IO.File]::Move("$dest\$f","$backup\$f")
                $changed += $f
            } else { throw "Missing $f" }
        }
        Set-Content -LiteralPath $state -Value $tag -Encoding ascii
        Set-Content -LiteralPath "$root\previous.txt" -Value (Split-Path $backup -Leaf) -Encoding ascii
    } catch {
        foreach ($f in $changed) {
            if ($present -contains $f) {
                if (Test-Path -LiteralPath "$dest\$f") { [IO.File]::Replace("$backup\$f","$dest\$f","$backup\$f.rejected") }
                else { [IO.File]::Move("$backup\$f","$dest\$f") }
            }
            else { Remove-Item -LiteralPath "$dest\$f" }
        }
        if (Test-Path "$backup\current.txt") { Copy-Item -LiteralPath "$backup\current.txt" -Destination $state -Force }
        elseif (Test-Path $state) { Remove-Item -LiteralPath $state }
        throw
    } finally {
        if ($tmp -and (Test-Path -LiteralPath $tmp)) { Remove-Item -LiteralPath $tmp -Force }
    }
    Write-WeeklyLog "Installed $tag. Previous files at $backup. Running background processes use their existing version until restarted."
}

$mutex = New-Object Threading.Mutex($false, 'Local\RustyFilesWeekly')
if (!$mutex.WaitOne(0)) { throw 'Another update is running' }
try {
    if ($Rollback) {
        $previous = Get-Content -LiteralPath "$root\previous.txt" -First 1
        if ($previous -notmatch '^backup-\d+$' -or !(Test-Path "$root\$previous\rustyfiles.exe")) { throw 'No previous installation' }
        $tag = if (Test-Path "$root\$previous\current.txt") { Get-Content "$root\$previous\current.txt" -First 1 } else { 'previous' }
        Install-WeeklyFiles "$root\$previous" $tag
        return
    }
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $api = 'https://api.github.com/repos/throb/rustyfiles'
    $release = Invoke-RestMethod "$api/releases/latest"
    $tag = $release.tag_name
    if ($tag -notmatch '^weekly-\d+-\d+$' -or $release.draft -or $release.prerelease) { throw 'Unexpected release' }
    $stable = (Invoke-RestMethod "$api/git/ref/heads/throb/stable").object.sha
    if (!$stable -or (Invoke-RestMethod "$api/git/ref/tags/$tag").object.sha -ne $stable) { throw 'Stable and release differ' }
    if ((Test-Path $state) -and (Get-Content $state -First 1) -eq $tag) { Write-WeeklyLog "$tag already installed"; return }
    $arch = if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64' -or $env:PROCESSOR_ARCHITEW6432 -eq 'ARM64') { 'arm64' } else { 'x64' }
    $zip = "windows-$arch.zip"
    $asset = @($release.assets | Where-Object name -eq $zip)
    if ($asset.Count -ne 1 -or $asset[0].digest -notmatch '^sha256:[a-f0-9]{64}$') { throw "Missing digest for $zip" }
    $stage = Join-Path $root ("download-" + [guid]::NewGuid())
    New-Item -ItemType Directory -Path $stage | Out-Null
    $ProgressPreference = 'SilentlyContinue'
    Invoke-WebRequest "https://github.com/throb/rustyfiles/releases/download/$tag/$zip" -UseBasicParsing -OutFile "$stage\$zip"
    if ("sha256:$((Get-FileHash -LiteralPath "$stage\$zip").Hash)" -ne $asset[0].digest) { throw 'Wrong package digest' }
    Expand-Archive -LiteralPath "$stage\$zip" -DestinationPath "$stage\files"
    foreach ($file in $files) { if (!(Test-Path -LiteralPath "$stage\files\$file" -PathType Leaf)) { throw "Missing $file" } }
    Write-WeeklyLog "Verified $tag at $stable"
    if (!$CheckOnly) { Install-WeeklyFiles "$stage\files" $tag }
} catch {
    Write-WeeklyLog $_.Exception.Message
    throw
} finally {
    if ($stage -and (Split-Path $stage -Parent) -eq $root -and (Split-Path $stage -Leaf) -match '^download-[0-9a-f-]{36}$') {
        Remove-Item -LiteralPath $stage -Recurse -Force
    }
    $mutex.ReleaseMutex()
    $mutex.Dispose()
}
