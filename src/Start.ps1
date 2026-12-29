#requires -Version 5.1
[CmdletBinding()]
param(
    [ValidateSet('Status','Game','Daily','Undo','Extras','Watch')]
    [string]$Action = 'Status',
    [string]$CallerSid = '',
    [switch]$Interactive
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 3
$WinPS = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$AppRoot = Join-Path ([Environment]::GetFolderPath('ProgramFiles')) '9950X3D Scheduler'
$StatePath = Join-Path $AppRoot 'state.json'
$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$UserSid = $identity.User.Value
$admin = ([Security.Principal.WindowsPrincipal]$identity).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
$code = 0
$guard = $null
$entered = $false
try {
    if ($PSVersionTable.PSEdition -ne 'Desktop' -or ![Environment]::Is64BitProcess) {
        throw '请使用系统自带的 64 位 Windows PowerShell 5.1。'
    }
    if ($CallerSid -and $CallerSid -ne $UserSid) { throw '请用同一个管理员账户同意 UAC。' }
    if ($Action -ne 'Status' -and !$admin) {
        if ($CallerSid -or $Action -eq 'Watch') { throw '需要管理员权限。' }
        $line = '-NoLogo -NoProfile -ExecutionPolicy Bypass -File "' + $PSCommandPath + '" ' + $Action + ' -CallerSid ' + $UserSid
        $child = Start-Process -FilePath $WinPS -ArgumentList $line -WorkingDirectory "$env:SystemRoot\System32" -Verb RunAs -WindowStyle Normal -Wait -PassThru
        exit $child.ExitCode
    }
    if ($Action -notin @('Watch','Status')) {
        $guard = New-Object Threading.Mutex($false,'Global\X3D9950SchedulerController')
        try { $entered = $guard.WaitOne(0) } catch [Threading.AbandonedMutexException] { $entered = $true }
        if (!$entered) { throw '已有切换任务，请稍后再试。' }
    }
    if (Test-Path -LiteralPath $AppRoot) {
        if ((Get-Item -LiteralPath $AppRoot -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) {
            throw '安装目录为重解析点，已停止。'
        }
    }
    . (Join-Path $PSScriptRoot 'Platform.ps1')
    . (Join-Path $PSScriptRoot 'Profile.ps1')
    . (Join-Path $PSScriptRoot 'Controller.ps1')
    . (Join-Path $PSScriptRoot 'Extras.ps1')
    Add-Type -TypeDefinition ([IO.File]::ReadAllText((Join-Path $PSScriptRoot 'Engine.cs')))
    $state = Get-State
    $ruleFile = if ($state) { Join-Path $AppRoot 'rules.json' } else { Join-Path (Split-Path -Parent $PSScriptRoot) 'rules.json' }
    if ($Action -in @('Status','Game','Extras')) { $rules = Read-Rules $ruleFile }
    switch ($Action) {
        'Status' { Show-Status $state $rules }
        'Watch' { Invoke-Logon }
        'Game' {
            if (!$state) { Install-Profile $rules } else { Invoke-Game $state $rules }
        }
        'Daily' {
            if (!$state) { throw '没有本工具创建的配置，未更改系统。' }
            if ($state.Phase -notin @('Game','Daily')) { throw '尚未完成启用，取消请用一键回滚。' }
            Stop-Watcher $state
            Restore-Profile $state
            Write-Host '选核已暂停。保留内核分组和可选微调，若此前手动切换计划则保留该计划。'
        }
        'Undo' {
            if (!$state) { Write-Host '没有本工具创建的配置，未更改系统。'; break }
            Remove-Installation $state
            Write-Host '本工具的配置已撤回。请使用 Windows 的“重启”完成恢复。' -ForegroundColor Green
        }
        'Extras' {
            if (!$state -or $state.Phase -notin @('Daily','Game')) { throw '请先完成主方案的安装与重启验证。' }
            Assert-GamesClosed $rules
            Invoke-Extras $state
        }
    }
} catch {
    Write-Host "未完成。$($_.Exception.Message)" -ForegroundColor Red
    $code = 1
} finally {
    if ($entered) { $guard.ReleaseMutex() }
    if ($guard) { $guard.Dispose() }
    if ($CallerSid -or ($Interactive -and $admin -and $code -eq 0)) { $null = Read-Host '按 Enter 关闭管理员窗口' }
}
exit $code
