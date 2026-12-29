#requires -Version 5.1
# Optional integration test only for a disposable GitHub-hosted Windows runner.
# Exercises Windows APIs on a throwaway inactive power scheme. No activation or reboot.
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
if ($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted') {
    throw 'This integration test is limited to GitHub-hosted runners.'
}
$root = Split-Path -Parent $PSScriptRoot
$src = Join-Path $root 'src'
$WinPS = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$AppRoot = Join-Path ([Environment]::GetFolderPath('ProgramFiles')) '9950X3D Scheduler'
$UserSid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
. (Join-Path $src 'Platform.ps1')
. (Join-Path $src 'Profile.ps1')
. (Join-Path $src 'Controller.ps1')
Add-Type -TypeDefinition ([IO.File]::ReadAllText((Join-Path $src 'Engine.cs')))
if (Get-OurTask) { throw 'Unexpected existing task' }
if (Get-Entry $MaskKey $MaskName) { throw 'Unexpected split on runner' }
$existing = Get-Entry 'HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows NT\CurrentVersion' 'CurrentBuild'
if (!$existing -or $existing.Kind -ne 'String') { throw 'Registry provider read failed' }
Write-Host 'PASS: registry reader (present and missing values)'
$rules = Read-Rules (Join-Path $root 'rules.json')
Assert-NoConflict $rules
Assert-GamesClosed $rules
$action = New-ScheduledTaskAction -Execute $WinPS -Argument $TaskArgs -WorkingDirectory $AppRoot
$trigger = New-ScheduledTaskTrigger -AtLogOn -User $UserSid
$principal = New-ScheduledTaskPrincipal -UserId $UserSid -LogonType Interactive -RunLevel Highest
$settings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
$definition = New-ScheduledTask -Action $action -Trigger $trigger -Principal $principal -Settings $settings
if ($definition.Actions[0].Arguments -cne $TaskArgs) { throw 'Task action differs' }
Write-Host 'PASS: create scheduled task definition in memory only'

$original = Get-ActivePlan
$trial = [pscustomobject]@{Original=$original;Game=[guid]::NewGuid().ToString()}
if (Test-PlanExists $trial.Game) { throw 'Scheme collision' }
try {
    foreach ($key in $Ac.Keys) {
        try { $null = Get-AcValue $Balanced $key }
        catch { Write-Host "Unsupported on runner: $($_.Exception.Message)" }
    }
    try { Invoke-Power /queryprofile $Balanced PROFILE_GAMEMODE PROCFREQMAX | Write-Host }
    catch { Write-Host "Unable to read GameMode on runner: $($_.Exception.Message)" }
    New-GamePlan $trial
    Assert-Plan $trial
    if ((Get-ActivePlan) -ne $original) { throw 'Active plan changed' }
    Write-Host 'PASS: create, configure and verify inactive gaming copy'
} finally {
    if ((Get-ActivePlan) -ne $trial.Game -and (Test-PlanExists $trial.Game)) {
        $null = Invoke-Power /delete $trial.Game
    }
}
if ((Test-PlanExists $trial.Game) -or (Get-ActivePlan) -ne $original) { throw 'Scheme cleanup failed' }
Write-Host 'PASS: trial removed, active plan preserved'
