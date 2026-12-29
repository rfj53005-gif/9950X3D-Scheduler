$MaskKey = 'HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Control\Session Manager\Kernel\KGroups\00'
$MaskName = 'SmallProcessorMask'
$GameKey = 'HKEY_CURRENT_USER\Software\Microsoft\GameBar'
$GameValue = 'AutoGameModeEnabled'
$TaskName = '9950X3D-Scheduler-CPU-Sets'
$TaskArgs = '-NoLogo -NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy RemoteSigned -File "' + (Join-Path $AppRoot 'Start.ps1') + '" Watch'
$StopFlag = Join-Path $AppRoot 'stop.flag'
$ReadyFlag = Join-Path $AppRoot 'ready.flag'
$Report = Join-Path $AppRoot 'status.txt'
$Payload = @('Start.ps1','Platform.ps1','Controller.ps1','Profile.ps1','Extras.ps1','Engine.cs')

function Read-Rules([string]$Path) {
    $rules = [IO.File]::ReadAllText($Path) | ConvertFrom-Json
    $used = @{}
    foreach ($group in 'Games','Background') {
        if ($rules.$group -isnot [array] -or !$rules.$group.Count) { throw "$group 必须是非空数组。" }
        foreach ($exe in $rules.$group) {
            if ($exe -isnot [string] -or $exe -notmatch '^[\p{L}\p{N}_+.-][\p{L}\p{N} _+.-]{0,126}\.exe$' -or
                $exe -in @('powershell.exe','pwsh.exe','System.exe','csrss.exe','lsass.exe','svchost.exe','wininit.exe','winlogon.exe','services.exe','dwm.exe','smss.exe')) {
                throw "仅接受应用程序文件名。请核对 $group。"
            }
            if ($used.ContainsKey($exe)) { throw "重复或冲突的进程规则 $exe" }
            $used[$exe] = $true
        }
    }
    return $rules
}
function Get-Layout {
    $version = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    $model = [Microsoft.Win32.Registry]::GetValue('HKEY_LOCAL_MACHINE\HARDWARE\DESCRIPTION\System\CentralProcessor\0','ProcessorNameString','')
    if ($version.InstallationType -ne 'Client' -or [int]$version.CurrentBuild -lt 26100 -or
        $model -notmatch '\bRyzen 9 9950X3D\b' -or ![Environment]::Is64BitProcess) {
        throw '限 Windows 11 x64（26100+）和 Ryzen 9 9950X3D，需开启 SMT。'
    }
    return [X3D.Cpu]::Read()
}
function Get-Boot {
    return (Get-CimInstance Win32_OperatingSystem).LastBootUpTime.ToUniversalTime().ToString('yyyyMMddHHmmss')
}
function Assert-NoConflict($Rules) {
    if (Get-Process -Name 'CPUSetSetter' -ErrorAction SilentlyContinue) {
        throw '检测到 CPU Set Setter 正在运行。请勿叠加使用。'
    }
    if (Get-ScheduledTask -TaskName 'CPUSetSetter' -ErrorAction SilentlyContinue | Where-Object { $_.State -ne 'Disabled' }) {
        throw '检测到 CPU Set Setter 自启任务。请先处理原方案。'
    }
    $argus = Join-Path $env:APPDATA 'dev.argus.taskmanager\settings.json'
    if (Test-Path -LiteralPath $argus) {
        $config = [IO.File]::ReadAllText($argus) | ConvertFrom-Json
        if ($config.PSObject.Properties['rules']) {
            foreach ($r in @($config.rules)) {
                if ($r -and $r.PSObject.Properties['enabled'] -and $r.enabled -and $r.PSObject.Properties['cores'] -and $r.cores -and
                    $r.PSObject.Properties['name'] -and ($Rules.Games + $Rules.Background) -contains $r.name) {
                    throw "Argus 中存在重叠的核心规则 $($r.name)。"
                }
            }
        }
    }
}
function Assert-GamesClosed($Rules) {
    $names = @($Rules.Games | ForEach-Object { [IO.Path]::GetFileNameWithoutExtension($_) })
    if (Get-Process -Name $names -ErrorAction SilentlyContinue) { throw '请先退出列表中的游戏，避免在对局中切换。' }
}
function Save-State($State) {
    $tmp = "$StatePath.tmp"
    [IO.File]::WriteAllText($tmp,($State | ConvertTo-Json -Depth 10),[Text.Encoding]::UTF8)
    if ([IO.File]::Exists($StatePath)) {
        [IO.File]::Replace($tmp,$StatePath,"$StatePath.prev",$true)
    } else {
        [IO.File]::Move($tmp,$StatePath)
    }
}
function Get-State {
    if (![IO.File]::Exists($StatePath)) { return $null }
    $s = [IO.File]::ReadAllText($StatePath) | ConvertFrom-Json
    if ($s.Version -ne 1 -or $s.Sid -ne $UserSid -or
        $s.Original -ne ([guid]$s.Original).ToString() -or $s.Game -ne ([guid]$s.Game).ToString() -or
        $s.Game -in @($s.Original,$Balanced) -or $s.Phase -notin @('Preparing','Pending','Daily','Game','Removing')) {
        throw '配置记录不匹配。请使用最初启用的 Windows 账户和对应版本。'
    }
    return $s
}
function Get-Entry([string]$Key,[string]$Name) {
    $k = Get-Item -LiteralPath ('Registry::' + $Key) -ErrorAction SilentlyContinue
    if (!$k) {
        if (Test-Path -LiteralPath ('Registry::' + $Key) -ErrorAction Stop) { throw "无法读取 $Key" }
        return $null
    }
    try {
        if ($k.GetValueNames() -notcontains $Name) { return $null }
        $kind = $k.GetValueKind($Name).ToString()
        if ($kind -notin @('DWord','String')) { throw "无法处理 $Name 的注册表类型 $kind。" }
        return [pscustomobject]@{ Kind = $kind; Data = $k.GetValue($Name) }
    } finally { $k.Dispose() }
}
function Test-Entry($A,$B) {
    if ($null -eq $A -or $null -eq $B) { return ($null -eq $A -and $null -eq $B) }
    return ($A.Kind -eq $B.Kind -and [string]$A.Data -ceq [string]$B.Data)
}
function Set-Entry([string]$Key,[string]$Name,$Entry) {
    if ($null -eq $Entry) {
        if ($null -ne (Get-Entry $Key $Name)) { Remove-ItemProperty -LiteralPath ('Registry::'+$Key) -Name $Name }
    } elseif ($Entry.Kind -eq 'DWord') {
        [Microsoft.Win32.Registry]::SetValue($Key,$Name,[int]$Entry.Data,[Microsoft.Win32.RegistryValueKind]::DWord)
    } elseif ($Entry.Kind -eq 'String') {
        [Microsoft.Win32.Registry]::SetValue($Key,$Name,[string]$Entry.Data,[Microsoft.Win32.RegistryValueKind]::String)
    } else { throw "不支持的类型 $($Entry.Kind)" }
    if (!(Test-Entry (Get-Entry $Key $Name) $Entry)) { throw "$Name 写入后回读不符。" }
}
function New-Change([string]$Key,[string]$Name,[string]$Kind,$Data) {
    $old = Get-Entry $Key $Name
    if ($null -ne $old -and $old.Kind -ne $Kind) { throw "$Name 类型异常，已停止。" }
    return [pscustomobject]@{ Key=$Key; Name=$Name; Old=$old; New=[pscustomobject]@{Kind=$Kind;Data=$Data} }
}
function Set-Change($Item) {
    if (!(Test-Entry (Get-Entry $Item.Key $Item.Name) $Item.Old)) { throw "$($Item.Name) 已被其他程序更改。" }
    Set-Entry $Item.Key $Item.Name $Item.New
}
function Undo-Change($Item) {
    $current = Get-Entry $Item.Key $Item.Name
    if (Test-Entry $current $Item.Old) { return }
    if (!(Test-Entry $current $Item.New)) { Write-Warning "$($Item.Name) 后来改过，保留当前值。"; return }
    Set-Entry $Item.Key $Item.Name $Item.Old
}
function Test-Mask {
    $m = Get-Entry $MaskKey $MaskName
    return ($null -ne $m -and $m.Kind -eq 'DWord' -and $m.Data -eq -65536)
}
function Assert-Clean($Layout) {
    if ($null -ne (Get-Entry $MaskKey $MaskName) -or !$Layout.Uniform) {
        throw '检测到已有 CPU 分组或旧方案。不能接管或覆盖，也不要叠加安装。'
    }
}
function Assert-Split($State) {
    if (!$State.OwnMask -or !(Test-Mask) -or !(Get-Layout).Split) {
        throw '未通过重启后的分组检查。须为 CCD0 等级 1、CCD1 等级 0。请查看状态或一键回滚。'
    }
}
function Set-GroupMask($State) {
    if ($null -ne (Get-Entry $MaskKey $MaskName)) { throw '已有分组值。' }
    # Record intent before the write. Never replace an existing mask.
    $State.OwnMask = $true
    Save-State $State
    $k = [Microsoft.Win32.Registry]::LocalMachine.CreateSubKey($MaskKey.Substring('HKEY_LOCAL_MACHINE\'.Length))
    try {
        if ($k.GetValueNames() -contains $MaskName) {
            $State.OwnMask = $false
            Save-State $State
            throw '其他程序已设置分组。'
        }
        $k.SetValue($MaskName,[int]-65536,[Microsoft.Win32.RegistryValueKind]::DWord)
        $k.Flush()
    } finally { $k.Dispose() }
    if (!(Test-Mask)) { throw '分组回读不符。' }
}
function Remove-GroupMask($State) {
    if (!$State.OwnMask) { return }
    if (Test-Mask) {
        Set-Entry $MaskKey $MaskName $null
    } elseif ($null -ne (Get-Entry $MaskKey $MaskName)) {
        Write-Warning '分组值后来改过，保留当前分组。'
    }
    $State.OwnMask = $false
    Save-State $State
}
