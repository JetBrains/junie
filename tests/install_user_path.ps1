#
# Regression test: Windows installers must preserve REG_EXPAND_SZ and unexpanded
# %VAR% entries in HKCU\Environment\Path when adding Junie's bin directory.
#
# Usage:
#   pwsh -NoProfile -File tests/install_user_path.ps1
#   powershell -NoProfile -File tests/install_user_path.ps1

$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path $PSScriptRoot -Parent
$installers = @(
  'install.ps1',
  'install-eap.ps1',
  'install-nightly.ps1',
  'install-experimental.ps1'
)

$passed = 0
$failed = 0

function Assert-Case($name, $title, $condition, $detail) {
  if ($condition) {
    Write-Host "PASS [$name] $title"
    $script:passed++
  } else {
    Write-Host "FAIL [$name] $title -- $detail" -ForegroundColor Red
    $script:failed++
  }
}

function Read-PathEntry($subKeyPath, $valueName = "Path") {
  $k = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($subKeyPath)
  try {
    $names = @($k.GetValueNames())
    $raw = $k.GetValue($valueName, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
    $kind = $k.GetValueKind($valueName)
    return [pscustomobject]@{
      Raw   = $raw
      Kind  = $kind
      Names = $names
    }
  } finally {
    $k.Close()
  }
}

$testRoot = "Software\JunieInstallPathTest-" + [guid]::NewGuid().ToString('N')
$prevJavaHome = $env:JAVA_HOME
$env:JAVA_HOME = "C:\JavaTest\jdk-21"

try {
  foreach ($name in $installers) {
    $source = Get-Content -Raw -LiteralPath (Join-Path $repoRoot $name)

    $usesLegacyPathApi = ($source -match '\[Environment\]::GetEnvironmentVariable\(\s*[''"]Path[''"]\s*,\s*[''"]User[''"]\s*\)') -or
                         ($source -match '\[Environment\]::SetEnvironmentVariable\(\s*[''"]Path[''"]')
    Assert-Case $name 'does not use Environment.Get/SetEnvironmentVariable for Path' `
      (-not $usesLegacyPathApi) "installer still calls [Environment]::Get/SetEnvironmentVariable for Path"

    $functionMatch = [regex]::Match($source, '(?ms)^function Add-ToUserPath\(.*?^\}')
    if (-not $functionMatch.Success) {
      Assert-Case $name 'Add-ToUserPath function present' $false "Add-ToUserPath function not found"
      continue
    }
    Invoke-Expression $functionMatch.Value

    $casePrefix = "$testRoot\$([System.IO.Path]::GetFileNameWithoutExtension($name))"
    $targetBin = Join-Path $env:USERPROFILE ".local\bin"

    $sub = "$casePrefix\expand_with_vars"
    $k = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($sub)
    $initial = "%USERPROFILE%\.dotnet\tools;%JAVA_HOME%\bin;%JUNIE_UNDEF_TEST_VAR%\bin"
    $k.SetValue("Path", $initial, [Microsoft.Win32.RegistryValueKind]::ExpandString)
    $k.Close()

    $added = Add-ToUserPath $targetBin $sub $false
    $res = Read-PathEntry $sub
    Assert-Case $name 'preserves REG_EXPAND_SZ and unexpanded %VAR% entries' `
      ($added -eq $true -and $res.Kind -eq [Microsoft.Win32.RegistryValueKind]::ExpandString -and $res.Raw -eq "$initial;$targetBin") `
      "added=$added kind=$($res.Kind) raw=$($res.Raw)"

    $addedAgain = Add-ToUserPath $targetBin $sub $false
    $resAgain = Read-PathEntry $sub
    Assert-Case $name 'does not duplicate when already present' `
      ($addedAgain -eq $false -and $resAgain.Kind -eq [Microsoft.Win32.RegistryValueKind]::ExpandString -and $resAgain.Raw -eq "$initial;$targetBin") `
      "added=$addedAgain kind=$($resAgain.Kind) raw=$($resAgain.Raw)"

    $sub = "$casePrefix\expand_no_vars"
    $k = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($sub)
    $k.SetValue("Path", "C:\Tools\bin", [Microsoft.Win32.RegistryValueKind]::ExpandString)
    $k.Close()

    $added = Add-ToUserPath $targetBin $sub $false
    $res = Read-PathEntry $sub
    Assert-Case $name 'preserves REG_EXPAND_SZ without %VAR%' `
      ($added -eq $true -and $res.Kind -eq [Microsoft.Win32.RegistryValueKind]::ExpandString -and $res.Raw -eq "C:\Tools\bin;$targetBin") `
      "added=$added kind=$($res.Kind) raw=$($res.Raw)"

    $sub = "$casePrefix\reg_sz_plain"
    $k = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($sub)
    $k.SetValue("Path", "C:\Tools\bin", [Microsoft.Win32.RegistryValueKind]::String)
    $k.Close()

    $added = Add-ToUserPath $targetBin $sub $false
    $res = Read-PathEntry $sub
    Assert-Case $name 'preserves REG_SZ when no %VAR% present' `
      ($added -eq $true -and $res.Kind -eq [Microsoft.Win32.RegistryValueKind]::String -and $res.Raw -eq "C:\Tools\bin;$targetBin") `
      "added=$added kind=$($res.Kind) raw=$($res.Raw)"

    $sub = "$casePrefix\reg_sz_with_var"
    $k = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($sub)
    $k.SetValue("Path", "%JAVA_HOME%\bin", [Microsoft.Win32.RegistryValueKind]::String)
    $k.Close()

    $added = Add-ToUserPath $targetBin $sub $false
    $res = Read-PathEntry $sub
    Assert-Case $name 'upgrades REG_SZ with %VAR% to REG_EXPAND_SZ' `
      ($added -eq $true -and $res.Kind -eq [Microsoft.Win32.RegistryValueKind]::ExpandString -and $res.Raw -eq "%JAVA_HOME%\bin;$targetBin") `
      "added=$added kind=$($res.Kind) raw=$($res.Raw)"

    $sub = "$casePrefix\missing_value"
    $k = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($sub)
    $k.Close()

    $added = Add-ToUserPath $targetBin $sub $false
    $res = Read-PathEntry $sub
    Assert-Case $name 'creates REG_EXPAND_SZ when Path value is missing' `
      ($added -eq $true -and $res.Kind -eq [Microsoft.Win32.RegistryValueKind]::ExpandString -and $res.Raw -eq $targetBin) `
      "added=$added kind=$($res.Kind) raw=$($res.Raw)"

    $sub = "$casePrefix\missing_subkey\Environment"
    $added = Add-ToUserPath $targetBin $sub $false
    $res = Read-PathEntry $sub
    Assert-Case $name 'creates missing subkey and REG_EXPAND_SZ Path' `
      ($added -eq $true -and $res.Kind -eq [Microsoft.Win32.RegistryValueKind]::ExpandString -and $res.Raw -eq $targetBin) `
      "added=$added kind=$($res.Kind) raw=$($res.Raw)"

    $sub = "$casePrefix\empty_path"
    $k = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($sub)
    $k.SetValue("Path", "", [Microsoft.Win32.RegistryValueKind]::ExpandString)
    $k.Close()

    $added = Add-ToUserPath $targetBin $sub $false
    $res = Read-PathEntry $sub
    Assert-Case $name 'handles empty Path without leading semicolon' `
      ($added -eq $true -and $res.Kind -eq [Microsoft.Win32.RegistryValueKind]::ExpandString -and $res.Raw -eq $targetBin) `
      "added=$added kind=$($res.Kind) raw=$($res.Raw)"

    $sub = "$casePrefix\trailing_semicolon"
    $k = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($sub)
    $k.SetValue("Path", "%JAVA_HOME%\bin;", [Microsoft.Win32.RegistryValueKind]::ExpandString)
    $k.Close()

    $added = Add-ToUserPath $targetBin $sub $false
    $res = Read-PathEntry $sub
    Assert-Case $name 'avoids double semicolon when Path ends with ;' `
      ($added -eq $true -and $res.Kind -eq [Microsoft.Win32.RegistryValueKind]::ExpandString -and $res.Raw -eq "%JAVA_HOME%\bin;$targetBin") `
      "added=$added kind=$($res.Kind) raw=$($res.Raw)"

    $sub = "$casePrefix\existing_unexpanded"
    $k = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($sub)
    $k.SetValue("Path", "%JAVA_HOME%\bin;%USERPROFILE%\.local\bin", [Microsoft.Win32.RegistryValueKind]::ExpandString)
    $k.Close()

    $added = Add-ToUserPath $targetBin $sub $false
    $res = Read-PathEntry $sub
    Assert-Case $name 'detects unexpanded %USERPROFILE%\.local\bin as already present' `
      ($added -eq $false -and $res.Kind -eq [Microsoft.Win32.RegistryValueKind]::ExpandString -and $res.Raw -eq "%JAVA_HOME%\bin;%USERPROFILE%\.local\bin") `
      "added=$added kind=$($res.Kind) raw=$($res.Raw)"

    $sub = "$casePrefix\existing_quoted_slash"
    $k = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($sub)
    $quotedUpper = '"' + $targetBin.ToUpperInvariant() + '\"'
    $k.SetValue("Path", "%JAVA_HOME%\bin;$quotedUpper", [Microsoft.Win32.RegistryValueKind]::ExpandString)
    $k.Close()

    $added = Add-ToUserPath $targetBin $sub $false
    $res = Read-PathEntry $sub
    Assert-Case $name 'detects quoted uppercase entry with trailing backslash' `
      ($added -eq $false -and $res.Raw -eq "%JAVA_HOME%\bin;$quotedUpper") `
      "added=$added raw=$($res.Raw)"

    $sub = "$casePrefix\existing_forward_slashes"
    $k = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($sub)
    $forwardSlashes = $targetBin.Replace('\', '/')
    $k.SetValue("Path", "%JAVA_HOME%\bin;$forwardSlashes/", [Microsoft.Win32.RegistryValueKind]::ExpandString)
    $k.Close()

    $added = Add-ToUserPath $targetBin $sub $false
    $res = Read-PathEntry $sub
    Assert-Case $name 'detects entry using forward slashes' `
      ($added -eq $false -and $res.Raw -eq "%JAVA_HOME%\bin;$forwardSlashes/") `
      "added=$added raw=$($res.Raw)"

    $sub = "$casePrefix\sibling_and_child"
    $k = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($sub)
    $siblings = "$targetBin-old;$targetBin\sub"
    $k.SetValue("Path", $siblings, [Microsoft.Win32.RegistryValueKind]::ExpandString)
    $k.Close()

    $added = Add-ToUserPath $targetBin $sub $false
    $res = Read-PathEntry $sub
    Assert-Case $name 'does not falsely match sibling or child paths' `
      ($added -eq $true -and $res.Raw -eq "$siblings;$targetBin") `
      "added=$added raw=$($res.Raw)"

    $sub = "$casePrefix\uppercase_path_name"
    $k = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($sub)
    $k.SetValue("PATH", "%JAVA_HOME%\bin", [Microsoft.Win32.RegistryValueKind]::ExpandString)
    $k.Close()

    $added = Add-ToUserPath $targetBin $sub $false
    $res = Read-PathEntry $sub "PATH"
    Assert-Case $name 'updates uppercase PATH value in place' `
      ($added -eq $true -and $res.Names.Count -eq 1 -and $res.Kind -eq [Microsoft.Win32.RegistryValueKind]::ExpandString -and $res.Raw -eq "%JAVA_HOME%\bin;$targetBin") `
      "added=$added names=$($res.Names -join ',') kind=$($res.Kind) raw=$($res.Raw)"
  }

  if (Get-Command Add-ToUserPath -ErrorAction SilentlyContinue) {
    $broadcastSub = "$testRoot\broadcast_check"
    $k = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($broadcastSub)
    $k.SetValue("Path", "%JAVA_HOME%\bin", [Microsoft.Win32.RegistryValueKind]::ExpandString)
    $k.Close()

    $added = Add-ToUserPath (Join-Path $env:USERPROFILE ".local\bin") $broadcastSub $true
    $realEnv = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey("Environment")
    try {
      $stray = @($realEnv.GetValueNames() | Where-Object { $_ -like 'JUNIE_PATH_REFRESH_*' })
    } finally {
      $realEnv.Close()
    }
    Assert-Case 'broadcast' 'broadcast succeeds without leaving stray HKCU\Environment values' `
      ($added -eq $true -and $stray.Count -eq 0) "added=$added stray=$($stray -join ',')"
  }
} finally {
  $env:JAVA_HOME = $prevJavaHome
  try {
    [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKeyTree($testRoot, $false)
  } catch { }
}

Write-Host '----'
Write-Host "PASS: $passed  FAIL: $failed"
if ($failed -ne 0) { exit 1 }
