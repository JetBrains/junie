# Run with powershell.exe or pwsh -NoProfile -File tests/local_spark_unified_memory.ps1.
$ErrorActionPreference = 'Stop'

$source = Get-Content -Raw (Join-Path $PSScriptRoot '../local/install.ps1')
foreach ($fn in @('Get-WindowsTotalRamMiB', 'Test-SparkUnifiedNvidiaGpu', 'Resolve-NvidiaMemoryInfo')) {
    $m = [regex]::Match($source, "(?ms)^function $fn \{.*?^\}")
    if (-not $m.Success) { throw "$fn not found in local/install.ps1" }
    Invoke-Expression $m.Value
}

$passed = 0
function Assert-Case([string]$Title, [bool]$Condition, [string]$Detail = '') {
    if (-not $Condition) { throw "FAIL [$Title] $Detail" }
    Write-Host "PASS $Title"
    $script:passed++
}

# 1. RTX Spark 64 GB with 8 GB dedicated carveout + ~54.7 GiB OS RAM.
$r = Resolve-NvidiaMemoryInfo -Name 'NVIDIA RTX Spark N1X (6144-core Blackwell RTX GPU)' -RawMemoryMiB '8192' -ComputeCapability '12.1' -SystemRamMiB 56044
Assert-Case 'RTX Spark 64 GB (8+56 split)' `
    ($r.UnifiedMemory -and $r.MemoryMiB -eq (8192 + 28022) -and $r.DedicatedMiB -eq 8192 -and $r.TotalUnifiedMiB -eq (8192 + 56044)) `
    "got $($r | ConvertTo-Json -Compress)"

# 2. RTX Spark 64 GB with 48 GB dedicated carveout + ~14.8 GiB OS RAM.
$r = Resolve-NvidiaMemoryInfo -Name 'NVIDIA RTX Spark N1X (6144-core Blackwell RTX GPU)' -RawMemoryMiB '49152' -ComputeCapability '12.1' -SystemRamMiB 15155
Assert-Case 'RTX Spark 64 GB (48+16 split)' `
    ($r.UnifiedMemory -and $r.MemoryMiB -eq (49152 + 7577) -and $r.TotalUnifiedMiB -eq (49152 + 15155)) `
    "got $($r | ConvertTo-Json -Compress)"

# 3. RTX Spark 128 GB with 64 GB dedicated carveout + 64 GB OS RAM.
$r = Resolve-NvidiaMemoryInfo -Name 'NVIDIA RTX Spark N1X (6144-core Blackwell RTX GPU)' -RawMemoryMiB '63936' -ComputeCapability '12.1' -SystemRamMiB 65516
Assert-Case 'RTX Spark 128 GB (64+64 split)' `
    ($r.UnifiedMemory -and $r.MemoryMiB -eq (63936 + 32758)) `
    "got $($r | ConvertTo-Json -Compress)"

# 4. RTX Spark 32 GB (8+24 split): allows 16 GB model, rejects 24 GB model.
$r = Resolve-NvidiaMemoryInfo -Name 'NVIDIA RTX Spark N1X (5120-core Blackwell RTX GPU)' -RawMemoryMiB '8192' -ComputeCapability '12.1' -SystemRamMiB 24576
Assert-Case 'RTX Spark 32 GB (8+24 split) allows 16 GB, blocks 24 GB' `
    ($r.UnifiedMemory -and $r.MemoryMiB -eq 20480 -and ($r.MemoryMiB + 256 -ge 16 * 1024) -and ($r.MemoryMiB + 256 -lt 24 * 1024)) `
    "got $($r | ConvertTo-Json -Compress)"

# 5. Unified GPU reporting [N/A] falls back to OS RAM.
$r = Resolve-NvidiaMemoryInfo -Name 'NVIDIA GB10' -RawMemoryMiB '[N/A]' -ComputeCapability '12.1' -SystemRamMiB 124928
Assert-Case 'GB10 with [N/A] uses full system RAM' `
    ($r.UnifiedMemory -and $r.MemoryMiB -eq 124928 -and $r.DedicatedMiB -eq 0) `
    "got $($r | ConvertTo-Json -Compress)"

# 6. Discrete 8 GB GPU (RTX 4060, cc 8.9) with 64 GB RAM must NOT get unified memory credit.
$r = Resolve-NvidiaMemoryInfo -Name 'NVIDIA GeForce RTX 4060' -RawMemoryMiB '8192' -ComputeCapability '8.9' -SystemRamMiB 65536
Assert-Case 'Discrete 8 GB RTX 4060 stays at 8192 MiB' `
    ((-not $r.UnifiedMemory) -and $r.MemoryMiB -eq 8192) `
    "got $($r | ConvertTo-Json -Compress)"

# 7. Discrete Blackwell 8 GB GPU (cc 12.0) must NOT match cc 12.1.
$r = Resolve-NvidiaMemoryInfo -Name 'NVIDIA GeForce RTX 5060' -RawMemoryMiB '8192' -ComputeCapability '12.0' -SystemRamMiB 65536
Assert-Case 'Discrete Blackwell RTX 5060 (cc 12.0) stays discrete' `
    ((-not $r.UnifiedMemory) -and $r.MemoryMiB -eq 8192) `
    "got $($r | ConvertTo-Json -Compress)"

# 8. Discrete GPU reporting [N/A] is rejected (returns $null).
$r = Resolve-NvidiaMemoryInfo -Name 'NVIDIA GeForce RTX 4090' -RawMemoryMiB '[N/A]' -ComputeCapability '8.9' -SystemRamMiB 65536
Assert-Case 'Discrete GPU with [N/A] returns null' ($null -eq $r) "got $r"

# 9. Verify no DLL loading (nvcuda.dll / Add-Type) is present in local/install.ps1.
Assert-Case 'No nvcuda.dll / DllImport in local/install.ps1' `
    ($source -notmatch 'nvcuda\.dll|DllImport') `
    'Found unexpected DLL interop'

Write-Host "PASS: $passed Spark unified-memory cases"
