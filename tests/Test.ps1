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

$src = Join-Path $root 'src'
Add-Type -TypeDefinition ([IO.File]::ReadAllText((Join-Path $src 'Engine.cs')))
function Assert-Throws([scriptblock]$Operation, [string]$Description) {
    $failed = $false
    try { & $Operation | Out-Null } catch { $failed = $true }
    Assert-True $failed $Description
}
function Set-U32([byte[]]$Data, [int]$Offset, [uint32]$Value) {
    [BitConverter]::GetBytes($Value).CopyTo($Data,$Offset)
}
$cache = New-Object byte[] (56*2)
$cores = New-Object byte[] (48*16)
$sets = New-Object byte[] (32*32)
foreach ($i in 0,1) {
    $off = 56*$i
    Set-U32 $cache $off 2
    Set-U32 $cache ($off+4) 56
    $cache[$off+8] = 3
    Set-U32 $cache ($off+12) ((96-64*$i)*1MB)
    Set-U32 $cache ($off+40) ([long]65535 -shl (16*$i))
}
foreach ($i in 0..15) {
    Set-U32 $cores ($i*48+4) 48
    $cores[$i*48+30] = 1
    Set-U32 $cores ($i*48+32) ([long]3 -shl (2*$i))
}
foreach ($i in 0..31) {
    Set-U32 $sets ($i*32) 32
    $sets[$i*32+14] = $i
}
Assert-True ([X3D.Cpu]::Decode($cache,$cores,$sets).Uniform) 'uniform classes before reboot'
foreach ($i in 0..7) { $cores[$i*48+9] = 1 }
Assert-Throws { [X3D.Cpu]::Decode($cache,$cores,$sets) } 'reject mismatched classes'
foreach ($i in 0..15) { $sets[$i*32+18] = 1 }
Assert-True ([X3D.Cpu]::Decode($cache,$cores,$sets).Split) 'expected split after reboot'
$bad = $cache.Clone()
Set-U32 $bad 12 32MB
Assert-Throws { [X3D.Cpu]::Decode($bad,$cores,$sets) } 'reject wrong cache'
$bad = $sets.Clone()
$bad[14] = 31
Assert-Throws { [X3D.Cpu]::Decode($cache,$cores,$bad) } 'reject missing logical CPU'
Assert-Throws { [X3D.Cpu]::Decode($cache,[byte[]]@(1,2,3),$sets) } 'reject malformed records'
Assert-True ([X3D.Sets]::PowerPlan() -ne [guid]::Empty) 'read live power plan GUID'
Assert-True ([X3D.Sets]::Inspect($PID) -match '^[0-9a-fA-F]{8,16}$') 'read own process CPU sets'

. (Join-Path $src 'Profile.ps1')
Assert-True ($Ac.Count -eq 25 -and $Ac.PROCFREQMAX -eq 5250 -and $Ac.PROCFREQMAX1 -eq 0) 'frequency input and AC settings'
Assert-True ($Ac.PERFEPP1 -eq 0 -and $Ac.PROCTHROTTLEMIN1 -eq 100 -and $Ac.SHORTTHREADRUNTIMETHRESHOLD -eq 5000) 'v5 parameters'
$liveId = Get-ActivePlan
Assert-True (Test-PlanExists $liveId) 'enumerate power schemes'
Assert-True ((Get-AcValue $liveId PROCTHROTTLEMIN) -le 100) 'parse live powercfg /qh'
Assert-Throws { Set-GamingPersonality $liveId } 'never modify active plan'
Assert-Throws { Set-GamingPersonality $Balanced } 'never modify Balanced'
if ($env:GITHUB_ACTIONS -eq 'true' -and $env:RUNNER_ENVIRONMENT -eq 'github-hosted') {
    # Only the current, disposable CI PowerShell process. The application never targets itself.
    $assignMethod = [X3D.Sets].GetMethod('Assign',[Reflection.BindingFlags]'NonPublic,Static')
    $selfExe = [IO.Path]::GetFileName((Get-Process -Id $PID).Path)
    $initial = [X3D.Sets]::Inspect($PID)
    Assert-True ($initial -eq '00000000') 'empty default set on CI worker'
    $owned = $assignMethod.Invoke($null,@([int]$PID,[string]$selfExe,[uint64]1))
    try {
        Assert-True ($null -ne $owned -and [X3D.Sets]::Inspect($PID) -eq '00000001') 'native apply and readback on CI process'
        $other = $assignMethod.Invoke($null,@([int]$PID,[string]$selfExe,[uint64]2))
        Assert-True ($null -eq $other) 'preserve existing CPU set'
    } finally { if ($null -ne $owned) { $owned.Dispose() } }
    Assert-True ([X3D.Sets]::Inspect($PID) -eq $initial) 'release only the owned CPU set'
}

$UserSid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
$WinPS = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$AppRoot = Join-Path ([IO.Path]::GetTempPath()) ('x3d-test-' + [guid]::NewGuid().ToString())
$StatePath = Join-Path $AppRoot 'state.json'
. (Join-Path $src 'Platform.ps1')
. (Join-Path $src 'Controller.ps1')
. (Join-Path $src 'Extras.ps1')
$rules = Read-Rules (Join-Path $root 'rules.json')
Assert-True ($rules.Games.Count -eq 3) 'load bundled rules'
Assert-True ((Get-DirectXValue 'Other=keep;VRROptimizeEnable=0;') -ceq 'Other=keep;VRROptimizeEnable=1;SwapEffectUpgradeEnable=1;') 'preserve unrelated DirectX preferences'
foreach ($entry in @('Enable-ScheduledTask','Start-ScheduledTask','Disable-ScheduledTask','Unregister-ScheduledTask','Set-NetAdapterAdvancedProperty')) {
    Assert-True ((Get-Command $entry).Parameters.ContainsKey('InputObject')) "$entry accepts an exact instance"
}
Assert-True ((Get-Command Set-NetAdapterAdvancedProperty).Parameters.ContainsKey('NoRestart')) 'no adapter restart'
$mockFields = @{}
foreach ($key in '*RSSProfile','*RssMaxProcNumber','*RssBaseProcNumber','*MaxRssProcessors','*EEE','*FlowControl','Unrelated') {
    $mockFields[$key] = [pscustomobject]@{RegistryKeyword=$key;RegistryValue=@('1')}
}
$mockRss = [pscustomobject]@{Enabled=$true;NumberOfReceiveQueues=8}
$delta = @(Get-NicChanges $mockFields $mockRss)
Assert-True ($delta.Count -eq 6 -and $delta.Key -notcontains 'Unrelated') 'only exact supported NIC fields'
$mockFields.Remove('*RSSProfile')
Assert-True (@(Get-NicChanges $mockFields $mockRss).Count -eq 2) 'skip incomplete RSS as a unit'

# All mutating OS calls below are simulated, with a unique temporary state folder.
$null = [IO.Directory]::CreateDirectory($AppRoot)
try {
    $badConfig = Join-Path $AppRoot 'invalid.json'
    [IO.File]::WriteAllText($badConfig,'{"Games":["CS2.exe"],"Background":["cs2.exe"]}')
    Assert-Throws { Read-Rules $badConfig } 'case-insensitive duplicate'
    [IO.File]::WriteAllText($badConfig,'{"Games":["*.exe"],"Background":["steam.exe"]}')
    Assert-Throws { Read-Rules $badConfig } 'reject wildcard'
    [IO.File]::Delete($badConfig)
    $script:reg = @{}
    function Get-Entry([string]$Key,[string]$Name) { return $script:reg["$Key|$Name"] }
    function Set-Entry([string]$Key,[string]$Name,$Entry) { $script:reg["$Key|$Name"] = $Entry }
    $uniform = [pscustomobject]@{Uniform=$true;Split=$false}
    $split = [pscustomobject]@{Uniform=$false;Split=$true}
    Assert-Clean $uniform
    Assert-Throws { Assert-Clean $split } 'reject existing split even without registry value'
    $script:mask = [pscustomobject]@{Kind='DWord';Data=-65536}
    Set-Entry $MaskKey $MaskName $script:mask
    Assert-Throws { Assert-Clean $uniform } 'reject an externally owned mask'
    $script:layout = $split
    function Get-Layout { return $script:layout }
    function Assert-NoConflict($Rules) {}
    function Assert-Plan($State) {}
    function Test-PlanExists([string]$Id) { return $true }
    function Get-ActivePlan { return $script:active }
    function Set-ActivePlan([string]$Id) { $script:active = $Id }
    $s = [pscustomobject]@{
        Version=1;Sid=$UserSid;Original=$Balanced;Game=[guid]::NewGuid().ToString()
        Phase='Pending';OwnMask=$true;OwnTask=$true;GameMode=$null;Desktop=$null;Nic=$null
    }
    $script:active = $s.Original
    $script:layout = $uniform
    Assert-Throws { Enable-Profile $s $rules } 'reject activation before split'
    Assert-True ($script:active -eq $s.Original) 'keep original plan on failed verification'
    $script:layout = $split
    Enable-Profile $s $rules
    $s = Get-State
    Assert-True ($s.Phase -eq 'Game' -and $script:active -eq $s.Game -and (Get-Entry $GameKey $GameValue).Data -eq 0) 'enable game mode after validation'
    Restore-Profile $s
    $s = Get-State
    Assert-True ($s.Phase -eq 'Daily' -and $script:active -eq $s.Original -and $null -eq (Get-Entry $GameKey $GameValue) -and (Test-Mask)) 'daily restores absent GameBar value and keeps split'
    Set-Entry $GameKey $GameValue ([pscustomobject]@{Kind='DWord';Data=1})
    Enable-Profile $s $rules
    Restore-Profile $s
    Assert-True ((Get-Entry $GameKey $GameValue).Data -eq 1) 'restore original nonzero GameBar value'
    $script:active = [guid]::NewGuid().ToString()
    $foreignPlan = $script:active
    Assert-Throws { Enable-Profile $s $rules } 'do not replace third-party power plan'
    Restore-Profile $s
    Assert-True ($script:active -eq $foreignPlan) 'preserve manual plan change'
    $s.Desktop = @(Get-DesktopChanges)
    Save-State $s
    $s = Get-State
    foreach ($item in $s.Desktop) { Set-Change $item }
    $item = $s.Desktop[0]
    Set-Entry $item.Key $item.Name ([pscustomobject]@{Kind='DWord';Data=50})
    Undo-Desktop $s
    Assert-True ((Get-Entry $item.Key $item.Name).Data -eq 50 -and $null -eq $s.Desktop) 'preserve later edits on desktop rollback'
    Remove-GroupMask $s
    Assert-True ($null -eq (Get-Entry $MaskKey $MaskName) -and !(Get-State).OwnMask) 'undo releases owned mask'
    Set-Entry $MaskKey $MaskName $script:mask
    Remove-GroupMask $s
    Assert-True (Test-Mask) 'undo does not release external mask'
    $s.Sid = 'different'
    Save-State $s
    Assert-Throws { Get-State } 'reject wrong owner'
} finally {
    foreach ($file in 'state.json','state.json.prev','state.json.tmp','invalid.json') {
        [IO.File]::Delete((Join-Path $AppRoot $file))
    }
    [IO.Directory]::Delete($AppRoot)
}
