# Windows 11 图片密码入口恢复（Bootstrap）

在 **Windows 11 24H2 / 25H2 / 26H2（26100.8875+）** 上，为**从未设置过图片密码**的账户重新打开系统自带的图片密码注册向导。

> 2026-07 的 KB5101650 之后，微软不再向未设置过图片密码的账户展示新建入口。
> 注册组件仍在系统里。这个脚本调用那个隐藏的注册向导，**走完一次之后，设置页里的“图片密码”
> 条目会回来（带“更改 / 删除”按钮）**，之后直接在设置里改就行。

## 为什么会有这个项目

我们只是想让照片上的手势解锁回来。翻了注册表、策略、旧版本组件，都不行；最后发现系统里
仍然注册着图片密码的 COM 注册向导，可以直接调用。中间踩的坑是：**向导以管理员权限运行时，
点“选择图片”后文件选择器会秒退、向导直接报“注册失败”**——不是系统拦死，而是权限用反了。
把它换成普通权限运行，选图 → 画手势 → 完成一次通过，`Win+L` 锁屏实测可用。

社区里没找到同用途的公开工具（见下文“调研”），所以把这个小工具和一个给 AI agent 用的
[SKILL.md](SKILL.md) 一起放出来。

## 文件

| 文件 | 说明 |
|---|---|
| `wizard.ps1` | 主脚本。调系统自带的图片密码注册向导；内置自动降权（管理员终端里启动也会经 Explorer 以普通权限重启自己） |
| `SKILL.md` | 给 AI agent 的 skill（Anthropic Agent Skills 格式）：前提、坑、流程、验证、失败排查 |
| `LICENSE` | MIT |

## 用法

```powershell
# 普通权限 PowerShell 即可；若当前是管理员终端，脚本会自动降权重启
powershell -NoProfile -ExecutionPolicy Bypass -File .\wizard.ps1

# 只自检降权链路，不打开向导
powershell -NoProfile -ExecutionPolicy Bypass -File .\wizard.ps1 -CheckOnly
```

然后按向导提示：验证账户密码 → 选择图片 → 画 3 个手势 → 重复一遍 → 完成。
日志在脚本同目录 `wizard.log`。

**成功判据**：
- `wizard.log` 出现 `wizard returned 0x00000000`
- `C:\ProgramData\Microsoft\Windows\SystemData\<SID>\ReadOnly\PicturePassword\background.png` 存在且时间是刚才
- 注册表 `HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Authentication\LogonUI\PicturePassword\<SID>` 有 `bgPath/bgcx/bgcy`
- `Win+L` 锁屏 → 画手势能解锁
- 设置 → 账户 → 登录选项 里出现“图片密码（更改 / 删除）”

## 前提

- Windows 11 26100.8875 / 26200.8875 / 26300+；旧版本本来就有入口，不必用本脚本。
- 账户**已设置过密码**（不能空密码）；**本地账户和微软账户都已实测成功**。微软账户需关闭「仅允许对此设备上的 Microsoft 帐户使用 Windows Hello 登录」选项（测试机 `DevicePasswordLessBuildVersion=0`）。
- 当前已登录的交互桌面会话（要有人点向导）。
- **不需要**旧系统盘、旧 DLL、改注册表、改策略。

## 原理

系统仍注册着图片密码的注册向导 COM 组件
`CLSID {0fafd998-c8e8-42a1-86d7-7c10c664a415}` → `Windows.UI.PicturePassword.dll`。
它实现私有接口 `{7fb17b98-97a2-42ad-911a-7eeec25ff600}`，vtable 索引 3 为：

```
int Run(IntPtr self, IntPtr ownerHwnd, int mode); // mode = 0
```

脚本创建一个 WinForms 顶层窗口，把它的 `Handle` 作为 owner 传给 `Run`。
关键条件：**必须是普通（非提权）令牌**，否则系统的文件选择器 `PickerHost.exe` 会秒退，
向导显示“注册失败”；owner 必须是非零的真实窗口句柄，否则按钮全灰。

## 已验证环境

- **① 本机**：Windows 11 26H2 build 26300.10251，本地管理员账户，PowerShell 5.1
  - 普通权限：注册返回 `0x00000000`，数据与注册表写入成功，`Win+L` 锁屏画手势可解锁
  - 管理员权限复测：同一脚本同一向导，点“选择图片”立即报“注册失败”（所以必须降权）
  - 2026-12-20 按 SKILL.md 完整重走一遍：`admin=False`，返回 0，数据时间戳更新
- **② 另一台笔记本（2026-12-20 晚，独立的新 agent 只凭本仓库链接 + 一段提示词完成）**：
  Windows 11 **家庭中文版** 26H2 build **26300.9974**，**MicrosoftAccount（微软账户）**；DSH 终端是管理员
  → 脚本自动经 Explorer 降权 → `wizard returned 0x00000000` → `background.png` 321,876 字节（21:45:26）、
  `bgcx=1083`、`bgcy=829`；用户本人随后 Win+L 锁屏画手势解锁，实测通过。
  微软账户的前提：没有启用「仅允许对此设备上的 Microsoft 帐户使用 Windows Hello 登录」
  （测试机 `DevicePasswordLessBuildVersion=0`）；该选项开启时密码类入口会被隐藏。
- ② 的 Win+L 手势解锁已由用户本人实测通过。
- 未实测：工作/学校账户、Windows 10、更老的 Windows 11 版本。

## 调研（截至 2026-12-20，GitHub 已登录后复核）

用 GitHub 官方 API 做的搜索（仓库搜索 8 组词、代码搜索 5 组、issue 搜索 6 组）：

- **仓库搜索** `picture password windows`（14）、`picturepassword`（8）、`picture password enrollment`（0）、
  `picture password enable`（9）、`picture password removed`（12）、`picture password registry`（1）、
  `picture password 26H2`（0）、`图片密码`（312）。命中的不是安卓/Ubuntu 的图片密码小工具、
  就是无关题目（描述里碰巧出现这些词），**没有一个是 Windows 11 上重新打开图片密码注册入口的工具**。
- **代码搜索**：私有接口 IID `7fb17b98-97a2-42ad-911a-7eeec25ff600` → **0 条**；
  `RunEnrollmentUX` → 23 条，全是 DLL 导出表 / 字符串 dump（WinDLLsExports、tracelogging-providers 等）、
  没有人写代码调用它；`0fafd998-…`(CLSID) → 23 条，也全是 CLSID 清单、提权笔记里的注册表条目；
  `PicturePasswordLogonProvider` → 24 条，同上。
- **issue 搜索**：`RunEnrollmentUX` 与那个 IID 均 **0 条**；`"picture password" 26H2` 只有 4 条无关结果。
- **网页搜索**（KB5101650 / 26H2 图片密码 恢复 / 重装 23H2 等）：只有媒体报道、Microsoft Q&A
  的“重装 23H2”建议和一些无效的注册表/策略教程。
- 媒体侧结论一致：微软称图片密码“不再向新用户开放注册”，已配置的仍可用；未见回滚。
  所以本工具属于“挖掘遗留入口”，不是微软官方支持的做法，随版本更新可能失效。

**“没搜到”不等于“首创”**：可能有私有仓库或没被 GitHub 索引的帖子。至少按上面这些检索，
没有发现同用途的公开项目。

## 免责声明 / 性质说明

- 非微软官方工具，与 Microsoft 无关，也未使用微软的商标或代码；"Windows" 仅用于说明适用系统。
  代码是原创的 PowerShell，MIT 许可，**不包含也不分发任何微软二进制文件**。
- **这不是绕过安全机制的漏洞利用**：向导要求输入该账户自己的密码，只有已登录并能通过账户
  验证的用户才能完成；不提升权限、不读取/破解他人口令、不修改系统文件或注册表、不绕过
  BitLocker 或任何认证。它只是调用了系统里仍然存在的、微软自家设置页早期使用的注册入口。
- 微软的说明是产品层面的“不再向新用户开放注册”，不是法律禁止。使用非官方支持的功能
  可能带来的是**不受支持**（升级后失效、无官方客服）而不是违法；但以上不是法律意见。
- 图片密码本身强度弱于 PIN / 生物识别，微软已把它标记为逐步淘汰。是否使用请自行判断风险，
  尤其不要在共享或高安全环境中使用。
- 如果将来某版本真的删掉了该 COM 组件，脚本会在创建对象 / QueryInterface 处失败，这是预期行为。
- 如需停止发布或删除仓库：`gh repo delete Bobby14i/windows-picture-password --yes`（不可恢复）。
