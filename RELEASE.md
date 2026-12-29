适用于 **Ryzen 9 9950X3D、16 核 32 线程、Windows 11 x64（内部版本 26100 及以上）** 的实验版。需满足 CPU 0–15 共享 96 MiB L3、CPU 16–31 共享 32 MiB L3。仅支持中文或英文 GameMode 输出能通过校验的系统。

下载 **9950X3D-Scheduler-v1.0.0-beta.1.zip**，完整解压后先看 README。退出游戏，双击 **一键启用.cmd**，确认 UAC 和分组提示，手动重启后登录原账户。使用 **检查状态.cmd** 查看结果。

- 3 个游戏、19 个后台进程使用 Windows CPU Sets。可在安装前编辑规则。
- 游戏计划独立存放。可切回原计划，也可一键撤销并手动重启。
- 桌面和 Realtek 5GbE 微调默认关闭。不移除 AMD 驱动，不强制分配设备中断。
- **已有 SmallProcessorMask 或其他选核工具的机器请勿叠加安装。**

此版本会写入实验性内核分组，并创建当前账户的最高权限登录任务。请先准备恢复途径。云端检查覆盖了 CPU Sets 接口、非活动电源副本和模拟回滚，尚未在目标 CPU 上做完整的重启与实战验证。

[说明与恢复方法](https://github.com/rfj53005-gif/9950X3D-Scheduler/blob/v1.0.0-beta.1/README.md)
