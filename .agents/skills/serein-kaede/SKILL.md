---
name: serein-kaede
description: 使用 Kaede CLI 在工作区 4 启动或复用 Serein 开发版预览，恢复用户原来的工作区和焦点。
---

测试优先隐藏窗口。交付 UI 预览时，在项目根目录运行

```sh
.agents/skills/serein-kaede/preview.sh
```

Kaede 按应用标识管理窗口。脚本把 Debug 构建装入项目内的 `.tmp/SereinDev.app`，以 `local.yfff.Serein.dev` 和 `SEREIN_BACKGROUND_PREVIEW=1` 启动。复用最新实例，更新时只请求本项目的开发版正常退出。若仍在运行，检查是否有待保存内容，勿强制退出。不要移动或关闭正式版。

窗口已在工作区 4 时保持原位。需要移动时，Kaede 的 `send 4` 会跟随焦点，脚本在移动后恢复原工作区和焦点。若预览中新开了窗口，再运行一次脚本。

用以下命令核对结果。交付时报告实际工作区和 Kaede 窗口 ID。ID 仅在当前 Kaede 会话内有效。

```sh
kaede status
kaede list-windows --json | jq '.clients[] | select(.app == "local.yfff.Serein.dev")'
```
