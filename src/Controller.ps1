function Get-OurTask {
    $result = @(Get-ScheduledTask -TaskPath '\' -ErrorAction Stop | Where-Object { $_.TaskName -eq $TaskName })
    if (!$result.Count) { return $null }
    $t = $result[0]
    if ($result.Count -ne 1 -or @($t.Actions).Count -ne 1 -or
        $t.Actions[0].Execute -ne $WinPS -or $t.Actions[0].Arguments -cne $TaskArgs -or
        $t.Description -ne "9950X3D Scheduler / $UserSid" -or $t.Principal.RunLevel -ne 'Highest' -or
        $t.Principal.UserId -notin @($UserSid,[Security.Principal.WindowsIdentity]::GetCurrent().Name,$env:USERNAME)) {
        throw '同名任务内容不匹配，保留原任务。'
    }
    return $t
}
function New-WatcherTask($State) {
    if (Get-OurTask) { throw '同名任务已存在。' }
    $action = New-ScheduledTaskAction -Execute $WinPS -Argument $TaskArgs -WorkingDirectory $AppRoot
    $trigger = New-ScheduledTaskTrigger -AtLogOn -User $UserSid
    $principal = New-ScheduledTaskPrincipal -UserId $UserSid -LogonType Interactive -RunLevel Highest
    $settings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
    $null = Register-ScheduledTask -TaskName $TaskName -TaskPath '\' -Action $action -Trigger $trigger -Settings $settings -Principal $principal -Description "9950X3D Scheduler / $UserSid"
    $State.OwnTask = $true
    Save-State $State
    if (!(Get-OurTask)) { throw '未能核实登录任务。' }
}
function Stop-Watcher($State) {
    if (!$State.OwnTask) { return }
    [IO.File]::WriteAllText($StopFlag,'stop')
    $task = Get-OurTask
    if (!$task) { return }
    $limit = [DateTime]::UtcNow.AddSeconds(25)
    while ($task.State -in @('Running','Queued')) {
        if ([DateTime]::UtcNow -gt $limit) { throw '选核任务尚未退出。请稍后重试，或重启后再回滚。' }
        Start-Sleep -Milliseconds 350
        $task = Get-OurTask
        if (!$task) { return }
    }
    if ($task.State -ne 'Disabled') { $null = Disable-ScheduledTask -InputObject $task }
    [IO.File]::Delete($ReadyFlag)
    # A login activation may have saved its GameBar backup while the caller was waiting.
    $latest = Get-State
    if ($latest -and $latest.Game -eq $State.Game) { $State.GameMode = $latest.GameMode }
}
function Start-Watcher($State) {
    $t = Get-OurTask
    if (!$State.OwnTask -or !$t) { throw '缺少本方案的登录任务。' }
    if ($t.State -eq 'Running' -and [IO.File]::Exists($ReadyFlag) -and ![IO.File]::Exists($StopFlag)) { return }
    Stop-Watcher $State
    [IO.File]::Delete($StopFlag)
    $null = Enable-ScheduledTask -InputObject (Get-OurTask)
    Start-ScheduledTask -InputObject (Get-OurTask)
    $limit = [DateTime]::UtcNow.AddSeconds(25)
    while ([DateTime]::UtcNow -lt $limit) {
        Start-Sleep -Milliseconds 350
        if ([IO.File]::Exists($ReadyFlag) -and (Get-OurTask).State -eq 'Running') { return }
    }
    throw "未确认选核任务启动。可查看 $Report"
}
function Enable-Profile($State,$Rules) {
    Assert-Split $State
    Assert-NoConflict $Rules
    Assert-Plan $State
    if ((Get-ActivePlan) -notin @($State.Original,$State.Game)) { throw '当前为其他电源计划，保留现状。' }
    if ($null -eq $State.GameMode) {
        $State.GameMode = New-Change $GameKey $GameValue 'DWord' 0
        Save-State $State
        Set-Change $State.GameMode
    } elseif (!(Test-Entry (Get-Entry $GameKey $GameValue) $State.GameMode.New)) {
        throw '游戏模式已手动调整，请先切回日常再启用。'
    }
    Set-ActivePlan $State.Game
    $State.Phase = 'Game'
    Save-State $State
}
function Restore-Profile($State) {
    if ((Get-ActivePlan) -eq $State.Game) {
        if (!(Test-PlanExists $State.Original)) {
            $backup = Join-Path $AppRoot 'Original.pow'
            if (![IO.File]::Exists($backup)) { throw '原计划及其备份均不存在，请先在 Windows 中选择其他计划。' }
            $null = Invoke-Power /import $backup $State.Original
        }
        Set-ActivePlan $State.Original
    }
    if ($null -ne $State.GameMode) {
        Undo-Change $State.GameMode
        $State.GameMode = $null
    }
    $State.Phase = 'Daily'
    Save-State $State
}
function Invoke-Logon {
    if ($PSScriptRoot -ne $AppRoot) { throw '仅安装目录中的登录任务可以启动选核。' }
    $s = Get-State
    if (!$s -or !$s.OwnTask -or $s.Phase -notin @('Pending','Game') -or [IO.File]::Exists($StopFlag)) { return }
    if ($s.Phase -eq 'Pending' -and (Get-Boot) -eq $s.Boot) { return }
    try {
        $rules = Read-Rules (Join-Path $AppRoot 'rules.json')
        if ($s.Phase -eq 'Pending') {
            Assert-GamesClosed $rules
            Enable-Profile $s $rules
        } else {
            Assert-Split $s
            Assert-NoConflict $rules
            if ((Get-ActivePlan) -ne $s.Game) { throw '当前电源计划已切换，不自动接管。' }
            Assert-Plan $s
        }
        if ([IO.File]::Exists($StopFlag)) { return }
        [IO.File]::WriteAllText($Report,"$(Get-Date -Format s)  分组与游戏计划已验证，启动进程选核。")
        [X3D.Sets]::Watch($AppRoot,[guid]$s.Game,$rules.Games,$rules.Background)
        if (![IO.File]::Exists($StopFlag)) {
            [IO.File]::WriteAllText($Report,"$(Get-Date -Format s)  电源计划已手动更改，选核已退出。请使用切回日常恢复游戏模式。")
        }
    } catch {
        $msg = $_.Exception.Message
        if (![IO.File]::Exists($StopFlag)) {
            try { Restore-Profile $s } catch { $msg += "  恢复失败 $($_.Exception.Message)" }
        }
        [IO.File]::WriteAllText($Report,"$(Get-Date -Format s)  自动启用失败。$msg  请检查状态，必要时一键回滚并重启。")
        throw $msg
    }
}
function Remove-Installation($State) {
    Stop-Watcher $State
    Restore-Profile $State
    $State.Phase = 'Removing'
    Save-State $State
    # Roll back CPU settings even if a previously tuned NIC has since been removed.
    Remove-GroupMask $State
    if ($State.OwnTask) {
        $task = Get-OurTask
        if ($task) { Unregister-ScheduledTask -InputObject $task -Confirm:$false }
        $State.OwnTask = $false
        Save-State $State
    }
    if (Test-OwnedPlan $State) {
        if ((Get-ActivePlan) -eq $State.Game) { throw '仍在使用游戏副本，未删除。' }
        $null = Invoke-Power /delete $State.Game
    }
    Undo-Extras $State
    # Never recursively delete a directory. Only remove known installation files.
    foreach ($name in $Payload + @('rules.json','Original.pow','ready.flag','stop.flag','status.txt','state.json.prev','state.json.tmp','state.json')) {
        [IO.File]::Delete((Join-Path $AppRoot $name))
    }
    if (![IO.Directory]::GetFileSystemEntries($AppRoot).Length) { [IO.Directory]::Delete($AppRoot) }
}
function Install-Profile($Rules) {
    $layout = Get-Layout
    Assert-Clean $layout
    Assert-NoConflict $Rules
    Assert-GamesClosed $Rules
    if (Get-OurTask) { throw '登录任务已存在，未覆盖。' }
    if (Test-Path -LiteralPath $AppRoot) { throw "安装目录已存在但缺少有效记录，未覆盖。$AppRoot" }
    if (!(Test-PlanExists $Balanced)) { throw '找不到系统平衡计划，未改动。' }
    $s = [pscustomobject]@{
        Version = 1; Sid = $UserSid; Original = Get-ActivePlan; Game = [guid]::NewGuid().ToString()
        Phase = 'Preparing'; Boot = Get-Boot; OwnMask = $false; OwnTask = $false
        GameMode = $null; Desktop = $null; Nic = $null
    }
    Write-Host '将新建游戏电源计划和当前账户的管理员登录任务，并写入实验性内核分组 FFFF0000。'
    Write-Host '此更改影响整台电脑，需要手动重启。可能增加功耗或导致不稳定。请确保有可用的恢复途径。' -ForegroundColor Yellow
    if ((Read-Host '确认启用请输入 Y，其他输入取消') -ne 'Y') { return }
    $null = New-Item -Path $AppRoot -ItemType Directory -ErrorAction Stop
    try {
        Save-State $s
        foreach ($item in $Payload) {
            [IO.File]::WriteAllBytes((Join-Path $AppRoot $item),[IO.File]::ReadAllBytes((Join-Path $PSScriptRoot $item)))
        }
        [IO.File]::WriteAllText((Join-Path $AppRoot 'rules.json'),($Rules | ConvertTo-Json -Depth 4))
        $backup = Join-Path $AppRoot 'Original.pow'
        $null = Invoke-Power /export $backup $s.Original
        if ((Get-Item -LiteralPath $backup).Length -lt 256) { throw '原计划备份不完整。' }
        Write-Host '正在准备并核验独立的游戏计划。'
        New-GamePlan $s
        New-WatcherTask $s
        Assert-Clean (Get-Layout)
        Assert-GamesClosed $Rules
        if ((Get-ActivePlan) -ne $s.Original) { throw '准备期间电源计划有变化。' }
        Set-GroupMask $s
        $s.Phase = 'Pending'
        Save-State $s
    } catch {
        $problem = $_.Exception.Message
        try { Remove-Installation $s } catch { throw "$problem  自动恢复未完成，请运行一键回滚。$($_.Exception.Message)" }
        throw "$problem  已撤回本次准备。"
    }
    Write-Host '准备完成。请使用 Windows 的“重启”。下次登录会自动验证分组，再启用游戏计划。' -ForegroundColor Green
    Write-Host '重启后双击“检查状态”查看结果。脚本不会主动重启电脑。'
}
function Invoke-Game($State,$Rules) {
    if ($State.Phase -in @('Preparing','Removing')) { throw '存在未完成的操作，请先运行一键回滚。' }
    if ($State.Phase -eq 'Pending' -and (Get-Boot) -eq $State.Boot) {
        Write-Host '已经准备好。请使用 Windows 的“重启”，然后登录原账户。'
        return
    }
    Assert-GamesClosed $Rules
    $task = Get-OurTask
    if (!$task -or !$State.OwnTask) { throw '登录任务不存在，请先回滚。' }
    if ($task.State -eq 'Running' -and ![IO.File]::Exists($ReadyFlag)) {
        throw '登录任务正在初始化，请稍后检查状态。'
    }
    try {
        Enable-Profile $State $Rules
        Start-Watcher $State
    } catch {
        $problem = $_.Exception.Message
        Stop-Watcher $State
        Restore-Profile $State
        throw $problem
    }
    Write-Host '游戏计划及 CPU Sets 选核已启用。' -ForegroundColor Green
}
function Show-Status($State,$Rules) {
    $top = Get-Layout
    $m = Get-Entry $MaskKey $MaskName
    $mask = if (!$m) { '未设置' } elseif ($m.Kind -eq 'DWord') { '{0:X8}' -f [int]$m.Data } else { $m.Kind }
    Write-Host "CCD0   CPU  0–15   96 MiB   等级 $($top.CacheClass)"
    Write-Host "CCD1   CPU 16–31   32 MiB   等级 $($top.FastClass)"
    Write-Host "SmallProcessorMask = $mask"
    Write-Host ((Invoke-Power /getactivescheme) -join ' ')
    $active = Get-ActivePlan
    Write-Host "交流频率上限输入（0 表示不限频）  CCD0 $(Get-AcValue $active PROCFREQMAX1) MHz   CCD1 $(Get-AcValue $active PROCFREQMAX) MHz"
    if (!$State) {
        Write-Host '本工具尚未安装。'
        if ($m -or !$top.Uniform) { Write-Warning '发现外部 CPU 分组，本工具不会接管。' }
    } else {
        Write-Host "配置阶段 $($State.Phase)    桌面选项 $([bool]$State.Desktop)    网卡选项 $([bool]$State.Nic)"
        if ($State.Phase -eq 'Pending') { Write-Host '等待正常重启后登录，或重启后重新运行一键启用。' }
        if ($State.Phase -eq 'Game') {
            try {
                Assert-Split $State
                Assert-Plan $State
                if ($active -ne $State.Game) { throw '已手动切换到其他电源计划。' }
                if (![IO.File]::Exists($ReadyFlag)) { throw '未检测到选核就绪标志。' }
                $watch = Get-ScheduledTask -TaskPath '\' -TaskName $TaskName -ErrorAction SilentlyContinue
                if ($watch -and $watch.State -eq 'Running') {
                    Write-Host '分组、计划参数、选核任务均通过检查。' -ForegroundColor Green
                } else { Write-Warning '计划和分组已核对，当前权限下无法确认选核任务正在运行。' }
            } catch { Write-Warning $_.Exception.Message }
        }
        if ([IO.File]::Exists($Report)) { Write-Host "最近一次任务记录  $([IO.File]::ReadAllText($Report))" }
        if ($State.Nic) { Show-Rss $State.Nic }
    }
    Write-Host '进程默认 CPU Sets   0000FFFF = CCD0   FFFF0000 = CCD1   00000000 = 无   ? = 无法读取'
    $rows = foreach ($group in 'Games','Background') {
        foreach ($name in $Rules.$group) {
            $live = @(Get-Process -Name ([IO.Path]::GetFileNameWithoutExtension($name)) -ErrorAction SilentlyContinue | Where-Object { $_.SessionId -eq [Diagnostics.Process]::GetCurrentProcess().SessionId })
            if (!$live.Count) { continue }
            $values = foreach ($p in $live) { try { [X3D.Sets]::Inspect($p.Id) } catch { '?' } }
            [pscustomobject]@{
                '进程'=$name; '目标'=if ($group -eq 'Games') { 'CCD0' } else { 'CCD1' }
                '数量'=$live.Count; '实测默认集合'=(@($values | Sort-Object -Unique) -join ', ')
            }
        }
    }
    if ($rows) { $rows | Format-Table -AutoSize | Out-Host } else { Write-Host '当前账户没有命中规则的进程。' }
}
