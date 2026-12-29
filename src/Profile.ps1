# Values from the AC gaming profile. Never write to the Balanced plan.
$Balanced = '381b4222-f694-41f0-9685-ff5bb260df2e'
$PlanName = '9950X3D Scheduler - Game'
$UsbGroup = '2a737441-1930-4402-8d77-b2bebba308a3'
$UsbSuspend = '48e6b7a6-50f5-4782-a5d4-53bb8f07e226'
$Ac = [ordered]@{
    HETEROPOLICY = 4
    SCHEDPOLICY = 4
    SHORTSCHEDPOLICY = 3
    HETEROCONTAINMENTPOLICY = 1
    SHORTTHREADRUNTIMETHRESHOLD = 5000
    CPMINCORES = 100
    CPMINCORES1 = 100
    PROCFREQMAX = 5250
    PROCFREQMAX1 = 0
    PROCTHROTTLEMIN = 0
    PROCTHROTTLEMIN1 = 100
    PERFEPP = 25
    PERFEPP1 = 0
    PERFINCTHRESHOLD = 30
    PERFDECTHRESHOLD = 10
    PERFINCTHRESHOLD1 = 10
    PERFDECTHRESHOLD1 = 5
    PERFDECPOL1 = 1
    PERFBOOSTPOL = 100
    LATENCYHINTUNPARK = 100
    LATENCYHINTUNPARK1 = 100
    LATENCYHINTPERF = 95
    LATENCYHINTPERF1 = 100
    HETEROCLASS1INITIALPERF = 100
    HETEROCLASS0FLOORPERF = 0
}
function Invoke-Power {
    try { $lines = & "$env:SystemRoot\System32\powercfg.exe" @args 2>&1 }
    catch { throw "powercfg $($args -join ' ') 失败。$($_.Exception.Message)" }
    if ($LASTEXITCODE -ne 0) { throw "powercfg $($args -join ' ') 失败。$($lines -join ' ')" }
    return $lines
}
function Get-ActivePlan { return [X3D.Sets]::PowerPlan().ToString() }
function Set-ActivePlan([string]$Id) {
    if ((Get-ActivePlan) -ne $Id) { $null = Invoke-Power /setactive $Id }
    if ((Get-ActivePlan) -ne $Id) { throw '切换电源计划后回读不符。' }
}
function Get-AcValue([string]$Id,[string]$Key,[string]$Group='SUB_PROCESSOR') {
    $output = @(Invoke-Power /qh $Id $Group $Key | Where-Object { $_ -match '\S' })
    # AC and DC are the last two lines. An unknown value must never parse as zero.
    if ($output.Count -lt 2 -or $output[-1] -notmatch '0x[0-9A-Fa-f]{8}\s*$' -or
        $output[-2] -notmatch '0x([0-9A-Fa-f]{8})\s*$') { throw "无法读取 $Key 的交流值。" }
    return [Convert]::ToUInt32($Matches[1],16)
}
function Test-PlanExists([string]$Id) {
    return [bool](@(Invoke-Power /list | Where-Object { $_ -match [regex]::Escape($Id) }).Count)
}
function Test-OwnedPlan($State) {
    $id = [string]$State.Game
    if ($id -eq $State.Original -or $id -eq $Balanced -or $id -ne ([guid]$id).ToString()) {
        throw '备份中的电源计划标识无效。'
    }
    $lines = @(Invoke-Power /list | Where-Object { $_ -match [regex]::Escape($id) })
    if ($lines.Count -eq 0) { return $false }
    if ($lines.Count -ne 1 -or !$lines[0].Contains($PlanName)) {
        throw '游戏副本名称已改变，保留现场。请核对并恢复副本名称。'
    }
    return $true
}
function Set-GamingPersonality([string]$Id) {
    if ($Id -eq $Balanced -or (Get-ActivePlan) -eq $Id) { throw '只能配置未启用的游戏副本。' }
    if ((Get-AcValue $Id PERSONALITY SUB_NONE) -ne 2) { throw '平衡计划类型不符。' }
    # Personality can silently change inherited values. Restore unrelated AC differences.
    $before = @(Invoke-Power /qh $Id)
    $null = Invoke-Power /setacvalueindex $Id SUB_NONE PERSONALITY 1
    $after = @(Invoke-Power /qh $Id)
    if ($before.Count -lt 100 -or $before.Count -ne $after.Count) { throw '无法比对计划副本。' }
    $group = ''
    $key = ''
    $index = -1
    for ($i = 0; $i -lt $before.Count; $i++) {
        $line = [string]$before[$i]
        if ($line -match '^\s{2}\S.*?GUID\s*[:：]\s*([0-9A-Fa-f-]{36})') { $group = $Matches[1]; $key = '' }
        if ($line -match '^\s{4}\S.*?GUID\s*[:：]\s*([0-9A-Fa-f-]{36})') { $key = $Matches[1] }
        if ($line -eq $after[$i]) { continue }
        if (!$key -or !$group -or $line -notmatch '0x([0-9A-Fa-f]{8})\s*$') { throw "无法识别计划变动，第 $i 行。" }
        $old = [Convert]::ToUInt32($Matches[1],16)
        if ($key -eq '245d8541-3943-4422-b025-13a784f679b7') { $index = $i; continue }
        $null = Invoke-Power /setacvalueindex $Id $group $key $old
    }
    $check = @(Invoke-Power /qh $Id)
    if ($index -lt 0 -or $check.Count -ne $before.Count) { throw '计划类型未通过核对。' }
    for ($i = 0; $i -lt $before.Count; $i++) {
        if ($i -ne $index -and $before[$i] -ne $check[$i]) { throw "副本有额外变化，第 $i 行。" }
    }
}
function Get-GameProfile([string]$Id) {
    Invoke-Power /queryprofile $Id PROFILE_GAMEMODE PROCFREQMAX | Where-Object { $_ -match '\S' }
}
function Assert-Plan($State) {
    if (!(Test-OwnedPlan $State)) { throw '游戏计划副本不存在。' }
    $id = $State.Game
    foreach ($key in $Ac.Keys) {
        if ((Get-AcValue $id $key) -ne $Ac[$key]) { throw "$key 回读不符。请回滚后再试。" }
    }
    if ((Get-AcValue $id PERSONALITY SUB_NONE) -ne 1 -or
        (Get-AcValue $id ASPM SUB_PCIEXPRESS) -ne 0 -or
        (Get-AcValue $id $UsbSuspend $UsbGroup) -ne 0) { throw '计划类型或外设电源项未通过核对。' }
    $profile = @(Get-GameProfile $id)
    if ($profile.Count -lt 6 -or ($profile -join ' ') -notmatch '75b0ae3f-bce0-45a7-8c89-c9611c25e100' -or
        $profile[-2] -notmatch '(未知|未指定|Unknown)\s*$') { throw 'GameMode 有频率覆盖或无法核实。已停止启用。' }
}
function New-GamePlan($State) {
    $id = $State.Game
    if ($id -eq $State.Original -or $id -eq $Balanced -or (Test-PlanExists $id)) { throw '游戏副本 GUID 冲突。' }
    $null = Invoke-Power /duplicatescheme $Balanced $id
    try {
        $null = Invoke-Power /changename $id $PlanName
        Set-GamingPersonality $id
        foreach ($key in $Ac.Keys) {
            $null = Invoke-Power /setacvalueindex $id SUB_PROCESSOR $key $Ac[$key]
        }
        $null = Invoke-Power /setacvalueindex $id SUB_PCIEXPRESS ASPM 0
        $null = Invoke-Power /setacvalueindex $id $UsbGroup $UsbSuspend 0
        Assert-Plan $State
    } catch {
        if ((Get-ActivePlan) -ne $id) { $null = Invoke-Power /delete $id }
        throw
    }
}
