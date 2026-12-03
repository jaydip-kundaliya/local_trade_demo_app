param([switch]$Format, [switch]$UseFvm)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
function Invoke-Sdk([string]$program, [string[]]$arguments) {
  if ($UseFvm) { & fvm $program @arguments } else { & $program @arguments }
  if ($LASTEXITCODE -ne 0) { throw "$program $arguments failed: $LASTEXITCODE" }
}
Push-Location $root
try {
  Invoke-Sdk 'dart' @('--version')
  Invoke-Sdk 'flutter' @('--version')
  $packages = @(Get-ChildItem packages -Recurse -Filter pubspec.yaml | ForEach-Object { $_.Directory.FullName })
  foreach ($directory in @($root) + $packages) {
    Push-Location $directory
    try {
      Invoke-Sdk 'flutter' @('pub','get')
      $paths = @('lib','test','integration_test') | Where-Object { Test-Path $_ }
      $files = @(foreach ($path in $paths) { Get-ChildItem $path -Recurse -Filter '*.dart' | Where-Object { $_.Name -notmatch '\.(g|freezed|gr)\.dart$' -and $_.Name -notmatch '\.config\.dart$' } | ForEach-Object { $_.FullName } })
      if ($files.Count -gt 0) {
        if ($Format) { Invoke-Sdk 'dart' (@('format') + $files) }
        Invoke-Sdk 'dart' (@('format','--output=none','--set-exit-if-changed') + $files)
      }
      Invoke-Sdk 'flutter' @('analyze')
      if (Test-Path test) { Invoke-Sdk 'flutter' @('test') }
    } finally { Pop-Location }
  }
} finally { Pop-Location }
