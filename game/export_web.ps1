param(
    [ValidateSet("release", "debug")]
    [string]$Mode = "release",
    [string]$GodotExe = "godot_console"
)

$ErrorActionPreference = "Stop"

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$repoRoot = Split-Path -Parent $scriptDir
$exportDir = Join-Path $repoRoot "web\game-export"
$outputHtml = Join-Path $exportDir "resonantia.html"

if (-not (Get-Command $GodotExe -ErrorAction SilentlyContinue)) {
    throw "Executavel '$GodotExe' nao encontrado no PATH. Instale a Godot 4.7.2+ ou passe -GodotExe."
}

New-Item -ItemType Directory -Path $exportDir -Force | Out-Null

$exportFlag = if ($Mode -eq "debug") { "--export-debug" } else { "--export-release" }
Write-Host "=== RESONANTIA: Godot Web Single-Thread Export ($Mode) ==="
Write-Host "Projeto: $scriptDir"
Write-Host "Saida:   $outputHtml"

& $GodotExe --headless --path $scriptDir $exportFlag "Web" $outputHtml
if ($LASTEXITCODE -ne 0) {
    throw "Falha ao exportar build Web da Godot (exit code $LASTEXITCODE). Verifique se os Export Templates da versao instalada estao presentes."
}

$requiredFiles = @(
    "resonantia.js",
    "resonantia.wasm",
    "resonantia.pck",
    "resonantia.audio.worklet.js",
    "resonantia.audio.position.worklet.js"
)
$totalBytes = 0
Write-Host ""
Write-Host "Artefatos gerados em web/game-export/:"
foreach ($fileName in $requiredFiles) {
    $fullPath = Join-Path $exportDir $fileName
    if (-not (Test-Path $fullPath)) {
        throw "Artefato obrigatorio ausente apos export: $fullPath"
    }
    $sizeBytes = (Get-Item $fullPath).Length
    $totalBytes += $sizeBytes
    $sizeMb = [Math]::Round($sizeBytes / 1MB, 2)
    Write-Host ("  - {0,-20} {1,6:N2} MB ({2} bytes)" -f $fileName, $sizeMb, $sizeBytes)
}

$totalMb = [Math]::Round($totalBytes / 1MB, 2)
Write-Host ("Total (js + wasm + pck): {0:N2} MB" -f $totalMb)
