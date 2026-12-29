#requires -Version 5.1
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
python tools/package.py
if ($LASTEXITCODE) { throw 'Package check failed' }
$file = Get-Item -LiteralPath '9950X3D-Scheduler-v1.0.0-beta.1.zip'
$expected = (Get-Content -LiteralPath ($file.FullName + '.sha256')).Split(' ')[0]
if ((Get-FileHash -Algorithm SHA256 -LiteralPath $file.FullName).Hash -ne $expected) { throw 'Checksum mismatch' }
Expand-Archive -LiteralPath $file.FullName -DestinationPath "$env:RUNNER_TEMP\X3D-package"
$bundle = Join-Path "$env:RUNNER_TEMP\X3D-package" $file.BaseName
Get-ChildItem -LiteralPath $bundle -File | ForEach-Object { Write-Host $_.Name }
foreach ($name in '一键启用.cmd','一键回滚.cmd','检查状态.cmd','切回日常.cmd','可选微调.cmd','src\Start.ps1','rules.json') {
  if (!(Test-Path -LiteralPath (Join-Path $bundle $name))) { throw "Missing $name in ZIP" }
}
Write-Host 'PASS: Windows extraction and filenames'
# Check the actual unzipped UTF-8 scripts on Windows PowerShell, including a read-only unsupported host.
$launcher = Join-Path $bundle 'src\Start.ps1'
if ((Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion').InstallationType -match 'Server') {
    $lines = & "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -NoLogo -NonInteractive -ExecutionPolicy Bypass -File $launcher Status
    if ($LASTEXITCODE -ne 1 -or ($lines -join ' ') -notmatch '9950X3D') { throw "Unexpected status result $lines" }
    Write-Host 'PASS: packaged launcher rejects unsupported OS'
    # GitHub's shell wrapper forwards the last native exit code, including this expected rejection.
    $global:LASTEXITCODE = 0
}
