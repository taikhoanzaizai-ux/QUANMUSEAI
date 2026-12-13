param(
    [Parameter(Mandatory = $true)][string]$InstallDir,
    [string]$PackTo
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
Add-Type -AssemblyName System.IO.Compression.FileSystem
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$repository = 'taikhoanzaizai-ux/QUANMUSEAI'
$assetName = 'MG-MUSE-win.zip'
$launcher = 'MG MUSE.exe'
$payload = @($launcher, 'bin', 'runtime')
$root = (Resolve-Path -LiteralPath $InstallDir).ProviderPath
$state = Join-Path $root '.qmg-update'
$versionFile = Join-Path $state 'version'
$headers = @{ 'User-Agent' = 'QUANMUSEAI-Updater'; Accept = 'application/vnd.github+json' }

function Assert-Payload([string]$Directory) {
    foreach ($file in @($launcher, 'bin\ffmpeg.exe', 'runtime\electron.exe', 'runtime\resources\app.asar')) {
        if (!(Test-Path -LiteralPath (Join-Path $Directory $file) -PathType Leaf)) {
            throw "Missing application file: $file"
        }
    }
}

function Get-MuseProcesses {
    $prefix = $root.TrimEnd('\') + '\'
    Get-Process | Where-Object {
        $_.ProcessName -in @('MG MUSE', 'electron', 'ffmpeg', 'mg-mcp-bridge') -and
        $_.Path -and $_.Path.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)
    }
}

function Start-Muse {
    if (!@(Get-MuseProcesses | Where-Object { $_.ProcessName -in @('MG MUSE', 'electron') }).Count) {
        Start-Process -FilePath (Join-Path $root $launcher) -WorkingDirectory $root
    }
}

function Close-Muse {
    $processes = @(Get-MuseProcesses)
    foreach ($process in $processes) {
        if ($process.MainWindowHandle -ne 0) { [void]$process.CloseMainWindow() }
    }

    $deadline = [DateTime]::UtcNow.AddSeconds(25)
    while (@(Get-MuseProcesses).Count) {
        if ([DateTime]::UtcNow -ge $deadline) {
            throw 'MG MUSE is still running. Finish the current job and close the app before retrying.'
        }
        Start-Sleep -Milliseconds 500
    }
}

function Expand-Release([string]$Zip, [string]$Directory) {
    $archive = [IO.Compression.ZipFile]::OpenRead($Zip)
    try {
        $prefix = [IO.Path]::GetFullPath($Directory).TrimEnd('\') + '\'
        foreach ($entry in $archive.Entries) {
            $name = $entry.FullName.Replace('\', '/')
            if ($name -cne $launcher -and $name -cnotmatch '^(bin|runtime)/[^:]*$') {
                throw "Unexpected archive entry: $name"
            }
            if ($name -match '(^|/)\.{1,2}(/|$)|:' -or [IO.Path]::IsPathRooted($name)) {
                throw "Invalid archive entry: $name"
            }
            $destination = [IO.Path]::GetFullPath((Join-Path $Directory $name))
            if (!$destination.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) {
                throw "Archive entry outside the staging directory: $name"
            }
        }
    } finally {
        $archive.Dispose()
    }
    [IO.Compression.ZipFile]::ExtractToDirectory($Zip, $Directory)
    Assert-Payload $Directory
}

function Apply-Release([string]$Directory, [string]$Backup, [string]$Version) {
    $installed = [Collections.Generic.List[string]]::new()
    $backedUp = [Collections.Generic.List[string]]::new()
    New-Item -ItemType Directory -Path $Backup | Out-Null
    try {
        foreach ($item in $payload) {
            $destination = Join-Path $root $item
            if (Test-Path -LiteralPath $destination) {
                Move-Item -LiteralPath $destination -Destination (Join-Path $Backup $item)
                $backedUp.Add($item)
            }
            Move-Item -LiteralPath (Join-Path $Directory $item) -Destination $destination
            $installed.Add($item)
        }
        Assert-Payload $root
        [IO.File]::WriteAllText("$versionFile.new", $Version)
        if ([IO.File]::Exists($versionFile)) {
            [IO.File]::Replace("$versionFile.new", $versionFile, [NullString]::Value)
        } else {
            [IO.File]::Move("$versionFile.new", $versionFile)
        }
    } catch {
        $originalError = $_
        foreach ($item in $installed) {
            Move-Item -LiteralPath (Join-Path $root $item) -Destination (Join-Path $Directory $item)
        }
        foreach ($item in $backedUp) {
            Move-Item -LiteralPath (Join-Path $Backup $item) -Destination (Join-Path $root $item)
        }
        $script:rollbackSucceeded = $true
        throw $originalError
    }
}

Assert-Payload $root

if ($PackTo) {
    $target = [IO.Path]::GetFullPath($PackTo)
    if ((Split-Path -Leaf $target) -cne $assetName) { throw "Use the filename $assetName" }
    if (Test-Path -LiteralPath $target) { throw "The output file already exists: $target" }
    $inputs = foreach ($item in $payload) { Join-Path $root $item }
    Compress-Archive -LiteralPath $inputs -DestinationPath $target -CompressionLevel Fastest
    Get-FileHash -LiteralPath $target -Algorithm SHA256
    return
}

New-Item -ItemType Directory -Force -Path $state | Out-Null
$lock = $null
$work = $null
$canLaunch = $false
$rollbackSucceeded = $false
try {
    $lock = [IO.File]::Open((Join-Path $state 'lock'), 'OpenOrCreate', 'ReadWrite', 'None')
} catch [IO.IOException] {
    Write-Host 'An update check is already running.'
    return
}

try {
    $canLaunch = $true
    try {
        $release = Invoke-RestMethod -UseBasicParsing -Headers $headers -TimeoutSec 15 -Uri "https://api.github.com/repos/$repository/releases/latest"
    } catch {
        if ($_.Exception.Response -and [int]$_.Exception.Response.StatusCode -eq 404) {
            Write-Host 'No published MG MUSE release yet. Opening the installed version.'
            return
        }
        throw
    }

    if ($release.tag_name -cnotmatch '^v(\d+\.\d+\.\d+)$') { throw 'Expected a release tag like v1.0.0.' }
    $latest = [version]$Matches[1]
    if (Test-Path -LiteralPath $versionFile) {
        $current = [version](Get-Content -LiteralPath $versionFile -Raw).Trim()
        if ($latest -le $current) { return }
    }

    $assets = @($release.assets | Where-Object { $_.name -ceq $assetName })
    if ($assets.Count -ne 1) { throw "Release $latest needs one asset named $assetName." }
    $asset = $assets[0]
    if ($asset.digest -notmatch '^sha256:([a-f0-9]{64})$') { throw 'Release asset has no SHA-256 digest.' }
    $digest = $Matches[1]
    $expectedUrl = "https://github.com/$repository/releases/download/$($release.tag_name)/$assetName"
    if ($asset.browser_download_url -cne $expectedUrl) { throw 'Unexpected release download URL.' }

    $work = Join-Path $state ([Guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $work | Out-Null
    $zip = Join-Path $work $assetName
    $staged = Join-Path $work 'staged'
    $backup = Join-Path $work 'backup'

    Write-Host "Downloading MG MUSE $latest..."
    $oldProgress = $ProgressPreference
    try {
        $ProgressPreference = 'SilentlyContinue'
        Invoke-WebRequest -UseBasicParsing -Uri $expectedUrl -OutFile $zip -TimeoutSec 900
    } finally {
        $ProgressPreference = $oldProgress
    }
    if ((Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash -ine $digest) {
        throw 'Release asset SHA-256 verification failed.'
    }
    Expand-Release $zip $staged

    if (@(Get-MuseProcesses).Count) {
        $answer = Read-Host 'MG MUSE is open. Finish current jobs before continuing. Close and reopen now? [y/N]'
        if ($answer -ine 'y') { return }
        Close-Muse
    }
    $canLaunch = $false
    Apply-Release $staged $backup $latest.ToString()
    $canLaunch = $true
    Write-Host "Installed MG MUSE $latest. Opening the app."
} catch {
    Write-Warning $_.Exception.Message
    if ($rollbackSucceeded) { $canLaunch = $true }
    if (!$canLaunch -and $work) { Write-Warning "Update files and backup folder: $work" }
} finally {
    try {
        if ($canLaunch) {
            Start-Muse
            if ($work) {
                $resolvedWork = (Resolve-Path -LiteralPath $work).ProviderPath
                if ([IO.Path]::GetDirectoryName($resolvedWork) -eq $state) {
                    Remove-Item -LiteralPath $resolvedWork -Recurse -Force
                }
            }
        }
    } finally {
        $lock.Dispose()
    }
}
