# ClipBridge

在 Mac 和 Windows 之间**双向同步剪贴板**，支持**文字、图片和文件**，所有数据都走 SSH。

Two-way clipboard sync (text, images, files) between a Mac and a Windows PC over SSH. No cloud and no extra open ports: the Mac connects to the Windows OpenSSH server, and that's it.

- 在 Mac 上按 ⌘C，到 Windows 上按 Ctrl+V，反过来也一样。
- 文件可以在访达和资源管理器之间直接复制粘贴，单次最大 2 GB（可调整）。超过上限时 Mac 会弹出通知。
- 以最后一次复制为准：大文件还没传完时又复制了别的内容（在哪台电脑上复制都算），旧的传输会立即取消，不会白传。
- Windows 锁屏时剪贴板无法写入，从 Mac 发来的内容会先暂存，解锁后自动放进剪贴板。
- 传输 20 MB 以上的文件时，Mac 右上角会显示一个进度窗口（两个方向都有），显示百分比、速度和剩余时间，传完显示"可以粘贴了"后自动消失。
- 通常 1 秒内到达。
- 连不上 Windows 时几乎不占资源：重试间隔从 2 秒逐步拉长，最长 60 秒一次。
- 密码管理器复制的密码不会被同步。

## 一键安装

先在 **Windows** 上做两件事：
1. 打开“设置 → 系统 → 可选功能”，添加 **OpenSSH 服务器**，然后在“服务”里把 `sshd` 设为自动启动并启动它。
2. 保持要同步的那个账号在桌面上**已登录**。

然后在 **Mac** 的终端里运行（把 `user@windows-ip` 换成你的 Windows 用户名和 IP）：

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/aling-coldstart/clipbridge/main/install.sh) user@windows-ip
```

如果已经 clone 了这个仓库，也可以直接运行：

```bash
./install.sh user@windows-ip
```

安装脚本会自动完成以下工作：
1. 检查 Mac 上的开发工具。如果缺少 Xcode Command Line Tools，会弹出安装窗口，装好后重新运行一次脚本即可。
2. 配置 SSH 免密登录。如果还没配置，脚本会生成密钥并装到 Windows 上，这一步需要你**输入一次 Windows 密码**，脚本不会保存它。管理员账号会自动使用 `administrators_authorized_keys`。
3. 在本机从源码编译 Mac 端程序，并注册为登录时自启的服务（launchd）。
4. 把接收脚本部署到 Windows 的 `%USERPROFILE%\clipbridge`，并注册一个登录时运行的计划任务。

重复运行安装脚本可以升级程序，或者改连另一台 Windows。

### 调整文件大小上限

默认单次最多同步 2 GB。想改的话，安装时设置 `CLIPBRIDGE_MAX_MB`（单位 MB），脚本会同时配置 Mac 和 Windows 两端：

```bash
CLIPBRIDGE_MAX_MB=4096 ./install.sh user@windows-ip
```

不设置就恢复默认的 2 GB。注意 ClipBridge 是"一复制就传"，复制大文件时即使不粘贴也会传输一次。

## 卸载

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/aling-coldstart/clipbridge/main/uninstall.sh)
```

这会同时清理 Mac 和 Windows 两端。如果当时 Windows 连不上，可以之后在 Windows 上运行：

```
powershell -File %USERPROFILE%\clipbridge\uninstall-windows.ps1
```

## 工作原理

```
 Mac                                         Windows
┌──────────────────────────┐   SSH    ┌──────────────────────────────┐
│ clipbridge（launchd）     │─────────▶│ watch.ps1（SSH 会话中）       │
│  · 每 0.5s 读 changeCount │◀─ CLIP ──│  · 盯着 outbox\latest.txt     │
│  · tar | ssh 推送到 inbox │          ├──────────────────────────────┤
│  · scp 拉取 outbox        │          │ listener.ps1（桌面会话）      │
└──────────────────────────┘          │  · inbox → 写入剪贴板         │
                                      │  · 剪贴板变化 → 导出到 outbox  │
                                      └──────────────────────────────┘
```

- **始终由 Mac 主动连接 Windows**，所以 Mac 不需要打开“远程登录”。
- Mac 与 Windows 之间保持一条 SSH 长连接，Windows 剪贴板一变就通过它通知 Mac；其他传输复用这条连接（ControlMaster）。
- Windows 上必须由**桌面会话**里的进程读写剪贴板，因为 SSH 会话看不到桌面剪贴板，所以接收程序由计划任务在用户登录时启动。
- 同一份剪贴板可能同时包含多种格式，取用顺序是：文件 > 文字 > 图片。例如从 Excel 复制单元格时，传过去的是文字，而不是截图。
- 两端都有防回环机制：收到的内容不会被当成新的复制再传回去。
- 两端都会比对内容：有些软件会在你没有复制的时候改写剪贴板（比如划词翻译把选中的文字原样重写一遍，安全软件把复制的图片换成一个装着这张图的临时文件），内容没变就不会重新同步。所以想把完全相同的内容再发一次，需要先复制点别的。

## 文件位置

| | Mac | Windows |
|---|---|---|
| 程序 | `~/.local/bin/clipbridge` | `%USERPROFILE%\clipbridge\*.ps1` |
| 自启 | `~/Library/LaunchAgents/com.clipbridge.agent.plist` | 计划任务 `ClipBridge` |
| 日志 | `~/Library/Logs/clipbridge.log` | `%USERPROFILE%\clipbridge\listener.log` |
| 临时数据 | `~/.local/share/clipbridge/` | `%USERPROFILE%\clipbridge\inbox`、`outbox` |

两端的日志超过 5 MB 时都会自动清空或轮转。临时数据只保留最近几份，并且旧的那几份加起来不超过大小上限；最近一份会保留，因为剪贴板里的文件可能还指向它。超过 24 小时的临时数据会全部自动删除，包括最近一份。

## 故障排查

- **完全不同步**：先看 Mac 日志里有没有 `connected to ...`。没有的话，在终端运行 `ssh -o BatchMode=yes user@windows-ip echo ok`，确认免密登录是否正常。
- **只有 Windows → Mac 不工作**：在 Windows 上运行 `powershell -File %USERPROFILE%\clipbridge\restart.ps1` 重启接收程序。
- **SSH 密钥带密码短语**：后台服务没法替你输入密码短语。可以把它存进钥匙串（`ssh-add --apple-use-keychain`），或者换用不带密码短语的密钥。
- **Windows 账号是管理员但免密登录失败**：确认公钥在 `C:\ProgramData\ssh\administrators_authorized_keys` 里，并且该文件只有 Administrators 和 SYSTEM 两个账户有权限。
- **粘贴出来的是旧内容**：复制后稍等 1 秒再粘贴。大文件需要更长时间，局域网里 1 GB 大约 10 到 20 秒，日志里会记录传输完成的时间。
- **文件粘贴不过来**：看 Mac 有没有弹出"文件太大"的通知，或者在日志里搜 `skip:`。需要的话可以调高上限。

## 安全

- 所有内容都通过你自己的 SSH 连接传输，不经过任何第三方服务。
- 带有 `org.nspasteboard.ConcealedType` 或 `TransientType` 标记的内容（1Password 等密码管理器使用这个标记）不会被同步。
- Windows 端只接受格式正确的剪贴板编号，防止路径穿越。
- 任何能用这个 Windows 账号登录 SSH 的人，都能写入它的剪贴板，所以请保管好你的 SSH 密钥。

## 开发

```bash
xcrun swiftc -O -o clipbridge mac/Sources/*.swift   # 编译 Mac 端
CLIPBRIDGE_HOST=user@windows-ip ./clipbridge        # 前台运行，日志直接输出到终端
```

Mac 端的测试（不读写剪贴板，不联网）：

```bash
# 内容比对
xcrun swiftc -o signature-tests mac/Sources/Signature.swift tests/signature.tests.swift && ./signature-tests
# 监听连接用的子进程读取（连接半死时不会卡住）
xcrun swiftc -o shell-tests mac/Sources/Config.swift mac/Sources/Shell.swift tests/shell.tests.swift && ./shell-tests
```

Windows 端的测试会启动一个真实的 listener 并改写剪贴板，建议在 SSH 会话里运行（SSH 会话有独立的剪贴板，不影响桌面）：

```
powershell -NoProfile -STA -ExecutionPolicy Bypass -File tests\listener.tests.ps1
```

## License

MIT
