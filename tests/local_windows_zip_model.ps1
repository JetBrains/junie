# Run with powershell.exe or pwsh -NoProfile -File tests/local_windows_zip_model.ps1.
$ErrorActionPreference = 'Stop'

$source = Get-Content -Raw (Join-Path $PSScriptRoot '../local/install.ps1')
foreach ($fn in @('Model-CompletionMarker', 'Test-ZipModelArchive', 'Test-ModelInstalled', 'Expand-ModelZip')) {
    $match = [regex]::Match($source, "(?ms)^function $fn \{.*?^\}")
    if (-not $match.Success) { throw "$fn not found in local/install.ps1" }
    Invoke-Expression $match.Value
}

if (-not (Test-ZipModelArchive 'Qwen4-35B-A3B-UD-Q3_K_XL' 'https://junie-local.erokhins.com/Qwen4-35B-A3B-UD-Q3_K_XL.zip')) {
    throw 'ZIP downloadUrl must be detected as a ZIP archive'
}
if (-not (Test-ZipModelArchive 'Qwen4-35B-A3B-UD-Q3_K_XL.zip' 'https://example.test/archive')) {
    throw 'ZIP archive name must be detected as a ZIP archive'
}
if (Test-ZipModelArchive 'Inkling-2-Mini-UD-Q3_K_XL.gguf' 'https://download.jetbrains.com/resources/junie-local/Inkling-2-Mini-UD-Q3_K_XL.gguf') {
    throw 'GGUF archive must not be detected as a ZIP archive'
}

$temp = Join-Path ([IO.Path]::GetTempPath()) ('junie-zip-model-' + [guid]::NewGuid().ToString('N'))
$Script:ModelsDir = Join-Path $temp 'models'
New-Item -ItemType Directory -Path $Script:ModelsDir -Force | Out-Null
try {
    # 1. Wrapped ZIP (Qwen4-35B-A3B-UD-Q3_K_XL/trunk40.gguf + pack/dense.bin)
    $wrappedSrc = Join-Path $temp 'wrapped-src\Qwen4-35B-A3B-UD-Q3_K_XL'
    New-Item -ItemType Directory -Path (Join-Path $wrappedSrc 'pack') -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $wrappedSrc 'trunk40.gguf') -Value 'trunk'
    Set-Content -LiteralPath (Join-Path $wrappedSrc 'pack\dense.bin') -Value 'dense'
    $wrappedZip = Join-Path $temp 'wrapped.zip'
    Compress-Archive -Path $wrappedSrc -DestinationPath $wrappedZip

    $wrappedTarget = Join-Path $Script:ModelsDir 'Qwen4-35B-A3B-UD-Q3_K_XL'
    Expand-ModelZip -ArchivePath $wrappedZip -TargetDir $wrappedTarget
    if (-not (Test-Path -LiteralPath (Join-Path $wrappedTarget 'trunk40.gguf') -PathType Leaf)) {
        throw 'Wrapped ZIP extraction missed trunk40.gguf'
    }
    if (-not (Test-Path -LiteralPath (Join-Path $wrappedTarget 'pack\dense.bin') -PathType Leaf)) {
        throw 'Wrapped ZIP extraction missed pack\dense.bin'
    }
    if (Test-Path -LiteralPath (Join-Path $wrappedTarget 'Qwen4-35B-A3B-UD-Q3_K_XL')) {
        throw 'Wrapped ZIP extraction double-nested the model folder'
    }

    # 2. Flat ZIP (trunk40.gguf + qwen4-bundle.json directly at archive root)
    $flatSrc = Join-Path $temp 'flat-src'
    New-Item -ItemType Directory -Path $flatSrc -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $flatSrc 'trunk40.gguf') -Value 'flat-trunk'
    Set-Content -LiteralPath (Join-Path $flatSrc 'qwen4-bundle.json') -Value '{}'
    $flatZip = Join-Path $temp 'flat.zip'
    Compress-Archive -Path (Join-Path $flatSrc '*') -DestinationPath $flatZip

    $flatTarget = Join-Path $Script:ModelsDir 'FlatBundle'
    Expand-ModelZip -ArchivePath $flatZip -TargetDir $flatTarget
    if (-not (Test-Path -LiteralPath (Join-Path $flatTarget 'trunk40.gguf') -PathType Leaf)) {
        throw 'Flat ZIP extraction missed trunk40.gguf'
    }
    if (-not (Test-Path -LiteralPath (Join-Path $flatTarget 'qwen4-bundle.json') -PathType Leaf)) {
        throw 'Flat ZIP extraction missed qwen4-bundle.json'
    }

    # 3. Test-ModelInstalled verifies both completion marker and extracted folder
    if (Test-ModelInstalled -ModelId 'Qwen4-35B-A3B-UD-Q3_K_XL' -ArchiveName 'Qwen4-35B-A3B-UD-Q3_K_XL' -IsZip $true) {
        throw 'Test-ModelInstalled must require completion marker'
    }
    New-Item -ItemType File -Path (Model-CompletionMarker 'Qwen4-35B-A3B-UD-Q3_K_XL') -Force | Out-Null
    if (-not (Test-ModelInstalled -ModelId 'Qwen4-35B-A3B-UD-Q3_K_XL' -ArchiveName 'Qwen4-35B-A3B-UD-Q3_K_XL' -IsZip $true)) {
        throw 'Test-ModelInstalled must pass when marker and folder exist'
    }
    Remove-Item -LiteralPath $wrappedTarget -Recurse -Force
    if (Test-ModelInstalled -ModelId 'Qwen4-35B-A3B-UD-Q3_K_XL' -ArchiveName 'Qwen4-35B-A3B-UD-Q3_K_XL' -IsZip $true) {
        throw 'Test-ModelInstalled must fail when extracted folder is missing'
    }

    Write-Host 'PASS: Windows ZIP model detection, wrapped/flat extraction, and install check'
} finally {
    Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
}
