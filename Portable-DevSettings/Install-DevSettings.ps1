<#
.SYNOPSIS
Installs the bundled Git aliases, git bim helpers, and Cmder customizations.
.DESCRIPTION
Requires Git for Windows and an existing Cmder installation. Backs up replaced
files and global Git configuration before writing. Does not copy credentials,
Git identity, command history, or machine-specific ConEmu settings.
Close Cmder before installing. Restart terminals after installation.
.EXAMPLE
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Install-DevSettings.ps1 -CmderRoot C:\Tools\Cmder
.EXAMPLE
.\Install-DevSettings.ps1 -SkipCmder
.PARAMETER CmderRoot
Destination Cmder installation. Defaults to the CMDER_ROOT environment variable.
.PARAMETER CmderConfigDirectory
Optional destination config directory, for installations using CMDER_CONFIG_DIR.
.PARAMETER InstallDirectory
Destination for the Git helpers and included Git configuration.
.PARAMETER SkipCmder
Install only Git settings and helper commands.
.PARAMETER NoPersistPath
Update PATH only for this PowerShell process, not the saved user environment.
#>
[CmdletBinding()]
param(
    [string]$CmderRoot = $env:CMDER_ROOT,
    [string]$CmderConfigDirectory = $env:CMDER_CONFIG_DIR,
    [string]$InstallDirectory = (Join-Path $env:LOCALAPPDATA 'PortableDevSettings'),
    [switch]$SkipCmder,
    [switch]$NoPersistPath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Invoke-Git {
    param([string[]]$GitArguments)

    $output = @(& $script:GitExecutable @GitArguments)
    if ($LASTEXITCODE -ne 0) {
        throw "Git failed (exit $LASTEXITCODE): git $($GitArguments -join ' ')"
    }
    return $output
}

$GitExecutable = Get-Command git.exe -CommandType Application -ErrorAction Stop |
    Select-Object -First 1 -ExpandProperty Source
$InstallDirectory = [IO.Path]::GetFullPath($InstallDirectory)
$payload = Join-Path $PSScriptRoot 'payload'
$helperNames = @('git-branchismerged.cmd', 'git-branchismerged.ps1')
$cmderNames = @(
    'user_aliases.cmd',
    'user_profile.cmd',
    'user_profile.ps1',
    'clink_settings',
    'cmder_prompt_config.lua',
    'time_prompt.lua'
)

$requiredFiles = @('git-settings.gitconfig') + $helperNames
if (-not $SkipCmder) {
    if (-not $CmderConfigDirectory) {
        if (-not $CmderRoot -or -not (Test-Path -LiteralPath (Join-Path $CmderRoot 'Cmder.exe') -PathType Leaf)) {
            throw 'Supply -CmderRoot pointing to an existing Cmder installation, or use -SkipCmder.'
        }
        $CmderConfigDirectory = Join-Path $CmderRoot 'config'
    }
    $CmderConfigDirectory = [IO.Path]::GetFullPath($CmderConfigDirectory)
    $requiredFiles += @($cmderNames | ForEach-Object { Join-Path 'cmder' $_ })
}
foreach ($name in $requiredFiles) {
    if (-not (Test-Path -LiteralPath (Join-Path $payload $name) -PathType Leaf)) {
        throw "Missing payload file: $name. Copy the entire Portable-DevSettings folder."
    }
}
if ($InstallDirectory.Contains(';')) {
    throw 'InstallDirectory cannot contain a semicolon because it will be added to PATH.'
}
if ($InstallDirectory.TrimEnd('\') -ieq $payload.TrimEnd('\')) {
    throw 'InstallDirectory must be different from the payload directory.'
}
if (-not $SkipCmder -and $CmderConfigDirectory.TrimEnd('\') -ieq (Join-Path $payload 'cmder').TrimEnd('\')) {
    throw 'CmderConfigDirectory must be different from the bundled Cmder payload.'
}

$null = New-Item -ItemType Directory -Path $InstallDirectory -Force
$backupDirectory = Join-Path $InstallDirectory ('backups\' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + [Guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $backupDirectory
Write-Host "Backups: $backupDirectory"

function Backup-File {
    param([string]$Path, [string]$Name)

    if (Test-Path -LiteralPath $Path -PathType Leaf) {
        Copy-Item -LiteralPath $Path -Destination (Join-Path $backupDirectory $Name)
    }
}

$globalCandidates = @((Join-Path $HOME '.gitconfig'))
if ($env:XDG_CONFIG_HOME) {
    $globalCandidates += Join-Path $env:XDG_CONFIG_HOME 'git\config'
}
else {
    $globalCandidates += Join-Path $HOME '.config\git\config'
}
if ($env:GIT_CONFIG_GLOBAL) {
    $globalCandidates += $env:GIT_CONFIG_GLOBAL
}
$index = 0
foreach ($path in ($globalCandidates | Select-Object -Unique)) {
    Backup-File -Path $path -Name "global-git-$index.config"
    $index++
}

foreach ($name in (@('git-settings.gitconfig') + $helperNames)) {
    $destination = Join-Path $InstallDirectory $name
    Backup-File -Path $destination -Name $name
    Copy-Item -LiteralPath (Join-Path $payload $name) -Destination $destination -Force
}

$includedConfig = Join-Path $InstallDirectory 'git-settings.gitconfig'
$existingIncludes = @(& $GitExecutable config --global --get-all include.path)
if ($LASTEXITCODE -notin @(0, 1)) {
    throw "Unable to read global Git includes (exit $LASTEXITCODE)."
}
if ($existingIncludes -notcontains $includedConfig) {
    $null = Invoke-Git @('config', '--global', '--add', 'include.path', $includedConfig)
}

if (-not $SkipCmder) {
    $null = New-Item -ItemType Directory -Path $CmderConfigDirectory -Force
    foreach ($name in $cmderNames) {
        $destination = Join-Path $CmderConfigDirectory $name
        Backup-File -Path $destination -Name "cmder-$name"
        Copy-Item -LiteralPath (Join-Path (Join-Path $payload 'cmder') $name) -Destination $destination -Force
    }
}

function Add-PathEntry {
    param([string]$CurrentPath, [string]$Entry)

    foreach ($part in ($CurrentPath -split ';')) {
        $expanded = [Environment]::ExpandEnvironmentVariables($part.Trim().Trim('"')).TrimEnd('\')
        if ($expanded -ieq $Entry.TrimEnd('\')) {
            return $CurrentPath
        }
    }
    if ([string]::IsNullOrWhiteSpace($CurrentPath)) {
        return $Entry
    }
    return $CurrentPath.TrimEnd(';') + ';' + $Entry
}

if (-not $NoPersistPath) {
    $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
    [IO.File]::WriteAllText((Join-Path $backupDirectory 'user-path.txt'), [string]$userPath)
    $newUserPath = Add-PathEntry -CurrentPath $userPath -Entry $InstallDirectory
    if ($newUserPath -cne $userPath) {
        [Environment]::SetEnvironmentVariable('Path', $newUserPath, 'User')
    }
    if ([Environment]::GetEnvironmentVariable('Path', 'User') -cne $newUserPath) {
        throw 'User PATH verification failed.'
    }
}
$env:PATH = Add-PathEntry -CurrentPath $env:PATH -Entry $InstallDirectory

foreach ($name in (@('git-settings.gitconfig') + $helperNames)) {
    $sourceHash = (Get-FileHash -LiteralPath (Join-Path $payload $name)).Hash
    if ((Get-FileHash -LiteralPath (Join-Path $InstallDirectory $name)).Hash -ne $sourceHash) {
        throw "Installed file verification failed: $name"
    }
}
if (-not $SkipCmder) {
    foreach ($name in $cmderNames) {
        $sourceHash = (Get-FileHash -LiteralPath (Join-Path (Join-Path $payload 'cmder') $name)).Hash
        if ((Get-FileHash -LiteralPath (Join-Path $CmderConfigDirectory $name)).Hash -ne $sourceHash) {
            throw "Cmder file verification failed: $name"
        }
    }
}

$keys = @(Invoke-Git @('config', '--file', $includedConfig, '--name-only', '--list'))
foreach ($key in $keys) {
    $expected = @(Invoke-Git @('config', '--file', $includedConfig, '--get', $key))
    $actual = @(Invoke-Git @('config', '--global', '--includes', '--get', $key))
    if (($actual -join "`n") -cne ($expected -join "`n")) {
        throw "Git setting verification failed: $key. Check later Git includes for overrides."
    }
}
& $GitExecutable bim help
if ($LASTEXITCODE -ne 0) {
    throw 'The installed git bim helper failed its help check.'
}

Write-Host 'Installation verified. Git identity and credentials were left unchanged.'
if ($NoPersistPath) {
    Write-Warning 'PATH was updated only for this process (-NoPersistPath).'
}
Write-Host 'Restart your terminals. In Cmder, verify: git aliases, git bim help, and alias gla.'
