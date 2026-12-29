# Optional, separate from the default CPU profile. Each group has its own baseline.
function Get-DirectXValue([string]$Previous) {
    $parts = @($Previous -split ';' | Where-Object {
        $_.Trim() -and $_ -notmatch '^\s*(VRROptimizeEnable|SwapEffectUpgradeEnable)\s*='
    })
    return (($parts + @('VRROptimizeEnable=1','SwapEffectUpgradeEnable=1')) -join ';') + ';'
}
function Get-DesktopChanges {
    $mm = 'HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile'
    $dx = 'HKEY_CURRENT_USER\Software\Microsoft\DirectX\UserGpuPreferences'
    $old = Get-Entry $dx 'DirectXUserGlobalSettings'
    $pref = if ($null -eq $old) { '' } else { [string]$old.Data }
    New-Change $mm 'SystemResponsiveness' DWord 10
    New-Change $mm 'NetworkThrottlingIndex' DWord -1
    New-Change "$mm\Tasks\Games" 'Scheduling Category' String 'High'
    New-Change 'HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\Dwm' 'OverlayTestMode' DWord 5
    New-Change $dx 'DirectXUserGlobalSettings' String (Get-DirectXValue $pref)
    foreach ($n in 'MouseSpeed','MouseThreshold1','MouseThreshold2') {
        New-Change 'HKEY_CURRENT_USER\Control Panel\Mouse' $n String '0'
    }
}
function Undo-Desktop($State) {
    if (!$State.Desktop) { return }
    foreach ($item in $State.Desktop) { Undo-Change $item }
    $State.Desktop = $null
    Save-State $State
}
function Enable-Desktop($State) {
    if ($State.Desktop) { throw '桌面项已有备份，不重复写入。' }
    $changes = @(Get-DesktopChanges | Where-Object { !(Test-Entry $_.Old $_.New) })
    if (!$changes.Count) { Write-Host '桌面项已是目标值。'; return }
    Write-Host '将调整 MMCSS、MPO、窗口化优化、VRR、鼠标加速。可能影响显示、功耗和鼠标手感。' -ForegroundColor Yellow
    foreach ($c in $changes) { Write-Host "  $($c.Name)  →  $($c.New.Data)" }
    if ((Read-Host '确认应用请输入 Y') -ne 'Y') { return }
    $State.Desktop = $changes
    Save-State $State
    try { foreach ($item in $changes) { Set-Change $item } }
    catch { $problem = $_.Exception.Message; Undo-Desktop $State; throw $problem }
    Write-Host '已写入并回读。请手动重启后对比效果。'
}
function Get-Realtek([string]$Id='') {
    $found = @(Get-NetAdapter -Physical -ErrorAction Stop | Where-Object {
        $_.InterfaceDescription -match '\bRealtek\b.*\b5GbE\b' -and
        ((!$Id -and $_.Status -eq 'Up') -or ($Id -and [string]$_.InterfaceGuid -eq $Id))
    })
    if ($found.Count -ne 1 -or [Management.Automation.WildcardPattern]::ContainsWildcardCharacters($found[0].Name)) {
        throw '找不到唯一匹配的 Realtek 5GbE 实体网卡，未对其他网卡操作。'
    }
    return $found[0]
}
function Get-NicFields($Card) {
    $fields = @{}
    foreach ($p in Get-NetAdapterAdvancedProperty -Name $Card.Name -AllProperties -ErrorAction Stop) {
        if ($p.RegistryKeyword -and @($p.RegistryValue).Count -eq 1 -and [string]@($p.RegistryValue)[0] -match '^\d+$') {
            $fields[$p.RegistryKeyword] = $p
        }
    }
    return $fields
}
function Get-NicChanges($Fields,$Rss) {
    $wanted = [ordered]@{
        '*EEE'='0'; '*SelectiveSuspend'='0'; 'EnableGreenEthernet'='0'
        'GigaLite'='0'; 'PowerSavingMode'='0'; '*FlowControl'='0'; '*InterruptModeration'='0'
    }
    $rssValues = [ordered]@{ '*RSSProfile'='2'; '*RssMaxProcNumber'='30'; '*RssBaseProcNumber'='16'; '*MaxRssProcessors'='8' }
    $missing = @($rssValues.Keys | Where-Object { !$Fields.ContainsKey($_) })
    if ($Rss -and $Rss.Enabled -and $Rss.NumberOfReceiveQueues -ge 8 -and !$missing.Count) {
        foreach ($k in $rssValues.Keys) { $wanted[$k] = $rssValues[$k] }
    } else {
        Write-Warning '缺少可完整备份的 RSS 字段，或 RSS 未启用、队列不足 8。跳过 RSS。'
    }
    foreach ($k in $wanted.Keys) {
        if (!$Fields.ContainsKey($k)) { continue }
        $old = [string]@($Fields[$k].RegistryValue)[0]
        if ($old -ne $wanted[$k]) { [pscustomobject]@{ Key=$k; Old=$old; New=$wanted[$k] } }
    }
}
function Set-NicField($Card,$Item,[switch]$Undo) {
    $key = $Item.Key
    $from = $Item.Old
    $to = $Item.New
    if ($Undo) { $from = $Item.New; $to = $Item.Old }
    $fields = Get-NicFields $Card
    if (!$fields.ContainsKey($key)) { throw "$key 不再可读，保留还原记录。" }
    $now = [string]@($fields[$key].RegistryValue)[0]
    if ($now -eq $to) { return }
    if ($now -ne $from) {
        if ($Undo) { Write-Warning "$key 已被手动修改，保留现值。"; return }
        throw "$key 发生变化，停止应用。"
    }
    # A literal * is part of many keyword names. Use the exact CIM object, never a wildcard selector.
    Set-NetAdapterAdvancedProperty -InputObject $fields[$key] -RegistryValue $to -NoRestart -ErrorAction Stop
    $check = Get-NicFields $Card
    if (!$check.ContainsKey($key) -or [string]@($check[$key].RegistryValue)[0] -ne $to) { throw "$key 写入后回读不符。" }
}
function Undo-Network($State) {
    if (!$State.Nic) { return }
    $card = Get-Realtek $State.Nic.Id
    $items = @($State.Nic.Changes)
    [array]::Reverse($items)
    foreach ($item in $items) { Set-NicField $card $item -Undo }
    $State.Nic = $null
    Save-State $State
}
function Enable-Network($State) {
    if ($State.Nic) { throw '网卡已有备份，不重复写入。' }
    $card = Get-Realtek
    $fields = Get-NicFields $card
    $rss = Get-NetAdapterRss -Name $card.Name -ErrorAction Stop
    $items = @(Get-NicChanges $fields $rss)
    if (!$items.Count) { Write-Host '没有可变更的受支持选项。'; return }
    Write-Host "目标网卡  $($card.Name)  $($card.InterfaceDescription)" -ForegroundColor Yellow
    foreach ($item in $items) { Write-Host "  $($item.Key)   $($item.Old) → $($item.New)" }
    Write-Host '可能影响吞吐、延迟、CPU 占用和网络稳定性。请勿在远程会话中试用。'
    if ((Read-Host '确认应用请输入 Y') -ne 'Y') { return }
    $State.Nic = [pscustomobject]@{Id=[string]$card.InterfaceGuid;Changes=$items}
    Save-State $State
    try { foreach ($item in $items) { Set-NicField $card $item } }
    catch { $problem = $_.Exception.Message; Undo-Network $State; throw $problem }
    Write-Host '已保存设置。未请求网卡重启。请手动重启电脑后检查实际 RSS 分配。'
}
function Show-Rss($Nic) {
    try {
        $card = Get-Realtek $Nic.Id
        $rss = Get-NetAdapterRss -Name $card.Name -ErrorAction Stop
        $cpus = @($rss.IndirectionTable | ForEach-Object { $_.ProcessorNumber } | Sort-Object -Unique)
        Write-Host "RSS 当前配置 $($rss.Profile)  队列 $($rss.NumberOfReceiveQueues)  间接表 CPU $($cpus -join ',')"
    } catch { Write-Warning "暂时不能读取 RSS。$($_.Exception.Message)" }
}
function Undo-Extras($State) {
    Undo-Desktop $State
    Undo-Network $State
}
function Invoke-Extras($State) {
    Write-Host '可选实验，每次只操作一组。切回日常会保留这些设置。'
    Write-Host '  1   应用桌面设置（MMCSS、MPO、窗口化优化、VRR、鼠标）'
    Write-Host '  2   应用 Realtek 5GbE 设置（节能、流控、中断调整、RSS）'
    Write-Host '  3   还原桌面设置'
    Write-Host '  4   还原网卡设置'
    switch (Read-Host '输入编号，其他输入取消') {
        '1' { Assert-Split $State; Enable-Desktop $State }
        '2' { Assert-Split $State; Enable-Network $State }
        '3' { Undo-Desktop $State; Write-Host '桌面还原操作已完成，请手动重启。' }
        '4' { Undo-Network $State; Write-Host '网卡还原操作已完成，请手动重启。' }
    }
}
