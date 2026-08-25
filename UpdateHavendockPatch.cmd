@echo off
chcp 65001 >nul
setlocal
set "HD_UPDATE_BATCH=%~f0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "$content=[IO.File]::ReadAllText($env:HD_UPDATE_BATCH);$marker=('# POWERSHELL'+'_START');$index=$content.LastIndexOf($marker);if($index -lt 0){throw 'Updater payload was not found.'};Invoke-Expression $content.Substring($index+$marker.Length)"
set "EXIT_CODE=%ERRORLEVEL%"
if not "%EXIT_CODE%"=="0" (
  echo.
  echo 最新版パッチの取得または適用に失敗しました。
) else (
  echo.
  echo 最新版パッチの適用が完了しました。
)
pause
exit /b %EXIT_CODE%
# POWERSHELL_START
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$releaseApi = 'https://api.github.com/repos/JUK-sait/HavendockCrossplayPatch/releases/latest'
$headers = @{ 'User-Agent' = 'HavendockCrossplayPatch-Updater' }
$temporaryRoot = Join-Path ([IO.Path]::GetTempPath()) ('HavendockPatchUpdate-' + [guid]::NewGuid().ToString('N'))

function Get-Sha256 {
    param([Parameter(Mandatory = $true)][string]$Path)

    $sha256 = [Security.Cryptography.SHA256]::Create()
    try {
        $stream = [IO.File]::OpenRead($Path)
        try {
            return ([BitConverter]::ToString($sha256.ComputeHash($stream))).Replace('-', '')
        }
        finally {
            $stream.Dispose()
        }
    }
    finally {
        $sha256.Dispose()
    }
}

$gameRoot = Split-Path -Parent $env:HD_UPDATE_BATCH
if (-not (Test-Path -LiteralPath (Join-Path $gameRoot 'Havendock.exe')) -or
    -not (Test-Path -LiteralPath (Join-Path $gameRoot 'Havendock_Data\Managed\YYZAssembly.dll'))) {
    throw 'このバッチをHavendock.exeと同じゲーム先頭フォルダーへ置いてください。'
}
$gameRoot = (Resolve-Path -LiteralPath $gameRoot).Path
New-Item -ItemType Directory -Path $temporaryRoot | Out-Null
try {
    Write-Output 'GitHubから最新Releaseを確認しています。'
    $release = Invoke-RestMethod -UseBasicParsing -Uri $releaseApi -Headers $headers -TimeoutSec 20
    $zipAssets = @($release.assets | Where-Object { $_.name -match '^HavendockCrossplayPatch-v\d+\.\d+\.\d+\.zip$' })
    if ($zipAssets.Count -ne 1) {
        throw '最新ReleaseのパッチZIPを一意に特定できません。'
    }
    $zipAsset = $zipAssets[0]
    $checksumName = $zipAsset.name + '.sha256'
    $checksumAssets = @($release.assets | Where-Object { $_.name -eq $checksumName })
    if ($checksumAssets.Count -ne 1) {
        throw '最新ReleaseのSHA-256ファイルを一意に特定できません。'
    }

    $zipPath = Join-Path $temporaryRoot $zipAsset.name
    $checksumPath = Join-Path $temporaryRoot $checksumName
    Write-Output "$($release.tag_name)をダウンロードしています。"
    Invoke-WebRequest -UseBasicParsing -Uri $zipAsset.browser_download_url -Headers $headers -OutFile $zipPath -TimeoutSec 120
    Invoke-WebRequest -UseBasicParsing -Uri $checksumAssets[0].browser_download_url -Headers $headers -OutFile $checksumPath -TimeoutSec 20

    $expectedHashText = (Get-Content -LiteralPath $checksumPath -Raw).Trim()
    if ($expectedHashText -notmatch '^(?<Hash>[A-Fa-f0-9]{64})(?:\s+.+)?$') {
        throw 'SHA-256ファイルの形式が不正です。'
    }
    $expectedHash = $Matches.Hash.ToUpperInvariant()
    $actualHash = Get-Sha256 -Path $zipPath
    if ($actualHash -ne $expectedHash) {
        throw 'ダウンロードしたZIPのSHA-256が一致しません。適用を中止します。'
    }

    $extractPath = Join-Path $temporaryRoot 'Extracted'
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [IO.Compression.ZipFile]::ExtractToDirectory($zipPath, $extractPath)
    $installers = @(Get-ChildItem -LiteralPath $extractPath -Recurse -File -Filter 'HavendockCrossplayPatch.ps1')
    if ($installers.Count -ne 1) {
        throw 'ZIP内のインストーラーを一意に特定できません。'
    }

    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $installers[0].FullName -GamePath $gameRoot
    if ($LASTEXITCODE -ne 0) {
        throw "パッチインストーラーが終了コード$LASTEXITCODEを返しました。"
    }
    Write-Output "$($release.tag_name)を適用しました。"
}
finally {
    if (Test-Path -LiteralPath $temporaryRoot) {
        Remove-Item -LiteralPath $temporaryRoot -Recurse -Force
    }
}
