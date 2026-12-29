# 9950X3D Scheduler

在 Windows 11 上，让 CS2、英雄联盟对局和赛博朋克 2077 优先使用带 3D V-Cache 的 CCD0，把浏览器、聊天、启动器等后台程序优先放在 CCD1。游戏计划和日常计划可手动切换。

**[下载 v1.0.0-beta.1 离线包](https://github.com/rfj53005-gif/9950X3D-Scheduler/releases/download/v1.0.0-beta.1/9950X3D-Scheduler-v1.0.0-beta.1.zip)** · [版本说明与校验文件](https://github.com/rfj53005-gif/9950X3D-Scheduler/releases/tag/v1.0.0-beta.1) · [Windows 自动检查](https://github.com/rfj53005-gif/9950X3D-Scheduler/actions/workflows/windows.yml)

> [!WARNING]
> 这是针对特定硬件布局的实验性方案。首次启用会写入系统级内核分组，影响所有账户，可能增加功耗、影响稳定性或导致启动异常。请先准备可用的备份和恢复途径。已有分组、CPU Set Setter 或其他选核方案时，请勿叠加。若只是查看当前电脑，双击 **检查状态.cmd** 即可。

## 三步启用

1. 下载上方 ZIP，解压到本地文件夹。退出游戏，先运行 **检查状态.cmd** 核对处理器布局。需要添加其他游戏时，先编辑 `rules.json`。
2. 双击 **一键启用.cmd**，使用同一个管理员账户确认 UAC。看完提示后输入 `Y`。脚本先备份原计划，再创建、配置和核对一个未激活的游戏副本。
3. 看到“准备完成”后，保存工作并选择 Windows 的 **重启**。登录原账户，等桌面稳定后运行 **检查状态.cmd**。只有分组和计划都通过检查，才会启用游戏计划。脚本不会主动重启电脑。

正常游戏状态应显示 `Game`、CCD0 等级 1、CCD1 等级 0、掩码 `FFFF0000`，交流频率上限输入为 CCD0 0、CCD1 5250 MHz。启动游戏后稍等几秒再查，观察实际进程的默认 CPU 集。若仍是 `Pending`，请确认做过正常重启并登录安装账户。若提示验证失败，先回滚。

| 双击入口 | 用途 |
| --- | --- |
| **一键启用.cmd** | 首次准备并安排重启后验证。日后从日常切回游戏时复用副本。 |
| **检查状态.cmd** | 只读查看拓扑、当前计划、频率输入、选核和已运行程序的默认 CPU 集。 |
| **切回日常.cmd** | 停止选核，禁用本工具的登录任务，恢复原电源计划与 Windows 游戏模式。保留内核分组及可选微调。 |
| **可选微调.cmd** | 单独应用或还原桌面、网卡设置。默认均关闭。 |
| **一键回滚.cmd** | 撤销本工具的分组值、任务、游戏副本及已选微调。最后手动重启。 |

请在游戏退出后切换。退出游戏不会自动切回日常。若手动改用第三个计划，选核会退出，运行“切回日常”可恢复 Windows 游戏模式并保留手动选中的计划。请用本工具的入口完成联动切换。

## 支持范围

- Ryzen 9 **9950X3D**，SMT 开启，16 核 32 线程。要求单处理器组、每核两个相邻逻辑处理器，CPU 0–15 共用 96 MiB L3，CPU 16–31 共用 32 MiB L3。
- Windows 11 x64 客户端，内部版本 26100 及以上。参数源于 26H2 上的配置。脚本会核对电源设置和中英文 GameMode 输出，版本号符合也可能因缺少项目被拒绝。
- 首次安装前，两组均需为效率等级 0，且没有 `SmallProcessorMask`。现有方案和备份不归本工具管理。检测到旧分组时会拒绝安装，运行回滚也不会撤销旧方案。
- 使用系统自带 64 位 Windows PowerShell 5.1 和 .NET Framework。需要可用的平衡计划、任务计划程序及本机 C# 编译支持。运行时无需联网或下载额外程序。

## 调度规则

| 目标 | 逻辑处理器 | 进程默认 CPU 集 | 默认规则 |
| --- | --- | --- | --- |
| CCD0 | 0–15 | `0000FFFF` | cs2.exe、League of Legends.exe、Cyberpunk2077.exe |
| CCD1 | 16–31 | `FFFF0000` | Chrome、Edge、微信、QQ、Discord、Steam WebHelper、英雄联盟客户端、WeGame 等 19 项 |

完整名单在 [rules.json](rules.json)。把游戏主进程文件名加入 `Games`，把后台程序加入 `Background`。每项只写一个带 `.exe` 的文件名，大小写不限，不接受路径和通配符。安装后使用的是 `%ProgramFiles%\9950X3D Scheduler\rules.json`。修改时先切回日常，用管理员权限编辑已安装的文件，再运行“一键启用”。

选核任务大约每两秒扫描一次当前登录会话。引擎调用 [Windows CPU Sets](https://learn.microsoft.com/en-us/windows/win32/procthread/cpu-sets)，跳过已有默认集合或拒绝访问的进程。停止时仅清除本次设置且仍与目标相符的集合。进程自行设置的线程位置、硬亲和性或系统调度都可能影响实际落点。显示 `00000000` 表示无默认集合，`?` 表示无法读取。任务管理器的“设置相关性”不能用来判断软选核是否生效。

未列出的程序由 Windows 调度。未添加的新游戏也可能优先跑在 CCD1。没有对所有反作弊兼容性、独占核心、固定频率或帧率提升的保证。

## 参数和系统改动

- 分组使用 `HKLM\SYSTEM\CurrentControlSet\Control\Session Manager\Kernel\KGroups\00` 下的 `SmallProcessorMask`，写入 DWORD `0xFFFF0000`。该方法为实验性配置。更换 CPU、改变 SMT 或核心数量前请先回滚并重启。
- [游戏计划](src/Profile.ps1) 基于平衡副本，仅改副本交流参数。CCD0 不限频、最小状态 100%、EPP 0。CCD1 输入 5250 MHz、最小状态 0%、EPP 25。两组最低唤醒设置为 100%，关闭副本的 PCIe ASPM 和 USB 选择性暂停。5250 是参数输入值，实际频率取决于硬件和负载。
- 采用 `HETEROPOLICY=4`、`SCHEDPOLICY=4`、`SHORTSCHEDPOLICY=3`、`HETEROCONTAINMENTPOLICY=1` 和 5000 微秒短线程阈值。可参考微软的[长线程调度说明](https://learn.microsoft.com/en-us/windows-hardware/customize/power-settings/configuration-for-hetero-power-scheduling-schedulingpolicy)和[短线程阈值说明](https://learn.microsoft.com/en-us/windows-hardware/customize/power-settings/configuration-for-hetero-power-scheduling-shortthreadruntimethreshold)。
- 游戏方案会暂时关闭当前账户的 Windows 游戏模式。原值和电源计划 GUID 记录在安装目录的 `state.json`，原计划另存为 `Original.pow`。原方案本身的参数保持不变。初次登录后创建的状态报告位于同一目录的 `status.txt`。
- 当前用户登录任务 `9950X3D-Scheduler-CPU-Sets` 以最高权限从 Program Files 中的已安装副本运行。请只运行可信来源的包。CMD 的执行策略参数仅用于本次启动。工具不卸载驱动，不写设备中断亲和性，不关闭 VBS、内存完整性或内存压缩，不改 BIOS 或游戏文件。

### 可选实验

主方案通过验证后，可打开 **可选微调.cmd**，一次只试一组，应用或恢复后手动重启。建议在相同场景比较帧时间、低帧、功耗和稳定性。

- **桌面** 会预览 [MMCSS](https://learn.microsoft.com/en-us/windows/win32/procthread/multimedia-class-scheduler-service) 三项设置、MPO、窗口化优化、VRR 和鼠标加速。更改会影响其他应用，出现显示或鼠标异常可用菜单第 3 项撤销。
- **网卡** 仅在唯一匹配的 Realtek 5GbE 物理网卡已连接时可用。尝试关闭驱动提供的 7 项节能、流控和中断调整选项。只有 RSS 已启用、至少 8 个队列且可备份全部目标字段时，才请求 ClosestStatic、CPU 16–30、最多 8 个处理器。使用 [NetAdapter 高级属性](https://learn.microsoft.com/en-us/powershell/module/netadapter/set-netadapteradvancedproperty) 的精确对象和 `-NoRestart`。重启后查看 [RSS](https://learn.microsoft.com/en-us/windows-hardware/drivers/network/standardized-inf-keywords-for-rss) 间接表，表项无法证明每个数据包的实际处理位置。若出现吞吐或延迟问题，用菜单第 4 项撤销。

## 恢复与故障处理

**能进桌面** 时，先退出游戏，运行 **一键回滚.cmd** 并正常重启。请保留安装目录直至撤销完成。只删除下载目录不会卸载。若网卡已移除或任务、副本改名，工具可能保留恢复记录并报错，请恢复原设备或名称后重试。已被手动改写的注册表值会尽量保留。若选核任务异常退出，重开受影响的应用或正常重启可释放进程级设置。

**桌面无法正常使用** 时，可尝试安全模式。仅在确认当前 Windows 是安装目标、安装前没有分组值且该值确由本工具写入时，才在管理员命令提示符查询以下单项。

```bat
reg.exe query "HKLM\SYSTEM\CurrentControlSet\Control\Session Manager\Kernel\KGroups\00" /v SmallProcessorMask
```

确认类型为 `REG_DWORD` 且仍为 `0xffff0000` 后，可单独清除该值，正常重启后再运行“一键回滚”清理其余配置。

```bat
reg.exe delete "HKLM\SYSTEM\CurrentControlSet\Control\Session Manager\Kernel\KGroups\00" /v SmallProcessorMask /f
```

不要在 WinRE 中把命令指向恢复环境自身的 HKLM。若无法进入安全模式，优先使用事先准备好的系统恢复途径。

## 验证范围

[自动测试](https://github.com/rfj53005-gif/9950X3D-Scheduler/actions/workflows/windows.yml) 在 GitHub 托管 Windows 虚拟机上检查 PowerShell 5.1 编码和语法、C# 编译、临时进程的 CPU Sets 设置与清除、独立电源副本的写入和回读、安装失败恢复及 ZIP 解压。Windows Server 缺少客户端 GameMode 配置时，先验证真实查询失败会撤回副本，再模拟该项读数测试成功路径。硬件拓扑、重启、登录和系统微调使用模拟数据或对象验证。

**尚未在目标 9950X3D 硬件上完成此发布版的全流程重启、网卡和游戏实测。** 请自行保留可用的恢复途径，避免在比赛前临时更改系统。
