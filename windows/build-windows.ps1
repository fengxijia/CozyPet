$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot
$env:Path = "$env:USERPROFILE\.cargo\bin;$env:Path"
foreach ($tool in @('node','npm.cmd','cargo')) {
  if (-not (Get-Command $tool -ErrorAction SilentlyContinue)) {
    throw "Missing $tool. Follow README.md to install Node.js, Rust and Visual Studio C++ Build Tools, then reopen PowerShell."
  }
}
function Run-Step([string]$Tool, [string[]]$Arguments) {
  & $Tool @Arguments
  if ($LASTEXITCODE -ne 0) { throw "$Tool failed (exit $LASTEXITCODE)." }
}
Run-Step 'npm.cmd' @('ci')
Run-Step 'npm.cmd' @('test')
Run-Step 'npm.cmd' @('run','build')
Run-Step 'cargo' @('test','--locked','--manifest-path','src-tauri/Cargo.toml')
Run-Step 'npm.cmd' @('run','tauri','--','build','--target','x86_64-pc-windows-msvc')
Write-Host 'Installer:' -ForegroundColor Green
Get-ChildItem 'src-tauri/target/x86_64-pc-windows-msvc/release/bundle/nsis/*-setup.exe' | Select-Object -ExpandProperty FullName
