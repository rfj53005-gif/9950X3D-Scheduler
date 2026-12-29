#requires -Version 5.1
# Controller flow using a temporary install folder and simulated OS adapters.
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$root = Split-Path -Parent $PSScriptRoot
$src = Join-Path $root 'src'
$WinPS = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$UserSid = 'test-user'
$AppRoot = Join-Path ([IO.Path]::GetTempPath()) ('X3D 临时目录 ' + [guid]::NewGuid().ToString())
$StatePath = Join-Path $AppRoot 'state.json'
. (Join-Path $src 'Platform.ps1')
. (Join-Path $src 'Profile.ps1')
. (Join-Path $src 'Controller.ps1')
. (Join-Path $src 'Extras.ps1')
function Read-Host { return 'Y' }
function Get-Boot { return $script:boot }
function Get-Layout {
    return [pscustomobject]@{Uniform=($script:boot -eq 'first');Split=($script:boot -eq 'second')}
}
function Assert-NoConflict($Rules) {}
function Assert-GamesClosed($Rules) {}
function Get-OurTask { if ($script:registered) { return [pscustomobject]@{ State='Ready' } } }
function New-WatcherTask($State) { $script:registered=$true; $State.OwnTask=$true; Save-State $State }
function Stop-Watcher($State) { $script:running=$false }
function Start-Watcher($State) {
    if ($script:failWatch) { throw 'test watcher failure' }
    $script:running=$true
}
function Unregister-ScheduledTask($InputObject,$Confirm) { $script:registered=$false }
function Get-ActivePlan { return $script:active }
function Set-ActivePlan([string]$Id) { $script:active=$Id }
function Test-PlanExists([string]$Id) { return ($Id -in @($Balanced,$script:copyId)) }
function New-GamePlan($State) { $script:copyId=$State.Game }
function Test-OwnedPlan($State) { return ($State.Game -eq $script:copyId) }
function Assert-Plan($State) { if (!(Test-OwnedPlan $State)) { throw 'No copy' } }
function Invoke-Power {
    if ($args[0] -eq '/export' -and $args[1] -eq (Join-Path $AppRoot 'Original.pow')) {
        [IO.File]::WriteAllBytes($args[1],(New-Object byte[] 512))
    } elseif ($args[0] -eq '/delete' -and $args[1] -eq $script:copyId) { $script:copyId='' }
    else { throw 'Unexpected powercfg call' }
}
function Get-Entry([string]$Key,[string]$Name) { return $script:reg["$Key|$Name"] }
function Set-Entry([string]$Key,[string]$Name,$Entry) { $script:reg["$Key|$Name"] = $Entry }
function Set-GroupMask($State) {
    $State.OwnMask=$true
    Save-State $State
    Set-Entry $MaskKey $MaskName ([pscustomobject]@{Kind='DWord';Data=-65536})
    if ($script:failStage) { throw 'test stage failure' }
}
function Assert-Cleared {
    if ((Test-Path -LiteralPath $AppRoot) -or (Test-Mask) -or $script:copyId -or $script:registered -or
        $script:active -ne $Balanced -or $script:running -or (Get-Entry $GameKey $GameValue)) {
        throw 'Simulated configuration was not fully cleaned up'
    }
}
$script:reg=@{}
$script:active=$Balanced
$script:copyId=''
$script:boot='first'
$script:registered=$false
$script:running=$false
$script:failWatch=$false
$script:failStage=$true
$rules = Read-Rules (Join-Path $root 'rules.json')
$failed = $false
try { Install-Profile $rules } catch {
    if ($_.Exception.Message -notmatch 'test stage failure') { throw }
    $failed = $true
}
if (!$failed) { throw 'Injected failure was swallowed' }
Assert-Cleared
Write-Host 'PASS: partial installation rolled back'
$script:failStage=$false
Install-Profile $rules
$s = Get-State
if ($s.Phase -ne 'Pending' -or !(Test-Mask) -or $script:active -ne $Balanced) { throw 'Changed plan before restart' }
foreach ($file in $Payload) {
    if (!(Test-Path -LiteralPath (Join-Path $AppRoot $file))) { throw "Missing $file" }
}
$rules = Read-Rules (Join-Path $AppRoot 'rules.json')
Invoke-Game $s $rules
if ($s.Phase -ne 'Pending' -or $script:running) { throw 'Unexpected activation before restart' }
Write-Host 'PASS: staged files and repeated pre-reboot activation'
$script:boot='second'
Invoke-Game $s $rules
if ($script:active -ne $s.Game -or !$script:running) { throw 'Failed to activate' }
Stop-Watcher $s
Restore-Profile $s
if ($script:active -ne $Balanced -or $script:running -or !(Test-Mask)) { throw 'Failed to pause' }
Write-Host 'PASS: simulated restart, activation, daily mode'
$script:failWatch=$true
$failed = $false
try { Invoke-Game $s $rules } catch {
    if ($_.Exception.Message -notmatch 'test watcher failure') { throw }
    $failed = $true
}
if (!$failed -or (Get-State).Phase -ne 'Daily' -or $script:active -ne $Balanced) { throw 'Watcher failure left plan active' }
Write-Host 'PASS: engine failure restores previous plan'
$script:failWatch=$false
Invoke-Game $s $rules
Remove-Installation (Get-State)
Assert-Cleared
Write-Host 'PASS: re-enable and remove all owned state'
