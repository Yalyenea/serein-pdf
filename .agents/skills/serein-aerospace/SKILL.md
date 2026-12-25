---
name: serein-aerospace
description: 在 AeroSpace 工作区 4 启动或复用 Serein 开发版，交付 UI 预览或安置可见测试窗口，保持用户前台焦点。
---

测试优先隐藏窗口。在项目根目录查开发版，按 PID 核对工作目录。不要操作正式版。

```sh
pgrep -fl '/(Debug|debug)/Serein$'
pid=填入开发版PID
lsof -a -p "$pid" -d cwd -Fn
```

复用最新实例。代码有更新时仅对已核实的开发版请求正常退出，若未退出则停止重启。

```sh
swift -e 'import AppKit; print(NSRunningApplication(processIdentifier: Int32(CommandLine.arguments[1])!)?.terminate() == true)' "$pid"
```

确认无实例后，在后台运行 `SEREIN_BACKGROUND_PREVIEW=1 just run`，重新查 PID。

用开发版或测试进程的 PID 移动窗口。列表为空时等待窗口创建再查。不要切换工作区或跟随窗口。

```sh
aerospace list-windows --monitor all --pid "$pid" --format '%{window-id}' |
while read -r wid; do
  aerospace move-node-to-workspace --window-id "$wid" 4
done
aerospace list-windows --monitor all --pid "$pid" --format '%{window-id} %{workspace}'
```

交付时报告工作区和开发版窗口 ID。
