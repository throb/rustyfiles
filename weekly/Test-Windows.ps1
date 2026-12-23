# Exercise the installer without a live account, network or real settings.
$ErrorActionPreference = 'Stop'
$old = $env:LOCALAPPDATA
$env:LOCALAPPDATA = (New-Item -ItemType Directory -Path (Join-Path ([IO.Path]::GetTempPath()) "rf-weekly-$([guid]::NewGuid())")).FullName
try {
    $testRoot = $env:LOCALAPPDATA
    $package = "$testRoot\package"
    $install = "$testRoot\Programs\rustyfiles"
    New-Item -ItemType Directory -Path $package,$install | Out-Null
    foreach ($name in 'rustyfiles.exe','directlook.exe','rustyfiles_dialog.dll','rustyfiles-shellguard.exe','rustyfiles-launcher.exe','rustyfiles-elevated.exe','LICENSE') {
        Set-Content "$package\$name" "new $name"
    }
    Set-Content "$install\rustyfiles.exe" 'original'
    Compress-Archive -Path "$package\*" -DestinationPath "$testRoot\test.zip"
    $digest = 'sha256:' + (Get-FileHash "$testRoot\test.zip").Hash
    function Invoke-RestMethod($Uri) {
        if ($Uri -like '*/releases/latest') {
            return @{tag_name='weekly-123-1'; assets=@(@{name='windows-x64.zip';digest=$digest},@{name='windows-arm64.zip';digest=$digest})}
        }
        return @{object=@{sha=('a'*40)}}
    }
    function Invoke-WebRequest($Uri,[switch]$UseBasicParsing,$OutFile) {
        Copy-Item "$testRoot\test.zip" $OutFile
    }
    & "$PSScriptRoot\Install-Windows.ps1" -CheckOnly
    if ((Get-Content "$install\rustyfiles.exe") -ne 'original') { throw 'Check-only wrote files' }
    & "$PSScriptRoot\Install-Windows.ps1"
    if ((Get-Content "$install\rustyfiles.exe") -ne 'new rustyfiles.exe') { throw 'Update failed' }
    & "$PSScriptRoot\Install-Windows.ps1" -Rollback
    if ((Get-Content "$install\rustyfiles.exe") -ne 'original' -or (Test-Path "$install\directlook.exe")) { throw 'Rollback failed' }
    $digest = 'sha256:' + ('0'*64)
    try { & "$PSScriptRoot\Install-Windows.ps1"; throw 'Accepted corrupt package' }
    catch { if ($_.Exception.Message -ne 'Wrong package digest') { throw } }
    if ((Get-Content "$install\rustyfiles.exe") -ne 'original') { throw 'Bad package altered install' }
    'All installer checks passed.'
} finally {
    $env:LOCALAPPDATA = $old
    if ((Split-Path $testRoot -Leaf) -match '^rf-weekly-[0-9a-f-]{36}$' -and (Split-Path $testRoot -Parent) -eq ([IO.Path]::GetTempPath()).TrimEnd('\')) {
        Remove-Item -LiteralPath $testRoot -Recurse -Force
    }
}
