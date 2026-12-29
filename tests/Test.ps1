#requires -Version 5.1
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$root = Split-Path -Parent $PSScriptRoot
function Assert-True([bool]$Pass, [string]$Description) {
    if (!$Pass) { throw "FAIL: $Description" }
    Write-Host "PASS: $Description"
}
foreach ($file in Get-ChildItem -LiteralPath $root -File -Recurse -Filter '*.ps1') {
    $tokens = $null
    $errors = $null
    $null = [Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$tokens, [ref]$errors)
    if (@($errors).Count) { throw ($errors | Out-String) }
    $bytes = [IO.File]::ReadAllBytes($file.FullName)
    Assert-True ([BitConverter]::ToString($bytes,0,3) -eq 'EF-BB-BF') "PS 5.1 encoding: $($file.Name)"
}
$cfg = Get-Content -LiteralPath (Join-Path $root 'rules.json') -Encoding UTF8 -Raw | ConvertFrom-Json
$allNames = @($cfg.Games) + @($cfg.Background)
Assert-True ($cfg.Games.Count -eq 3 -and $cfg.Background.Count -eq 19) '3 games, 19 background executables'
Assert-True (@($allNames | Sort-Object -Unique).Count -eq 22) 'no overlapping rules'
Assert-True ($cfg.Games -contains 'League of Legends.exe' -and $cfg.Background -contains 'LeagueClient.exe') 'match client and game separately'
