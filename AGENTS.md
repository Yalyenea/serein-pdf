# Serein

Swift + AppKit + PDFKit 原生 macOS 阅读器。先读 [PROJECT.md](PROJECT.md) 和 [README.md](README.md)。

## 开发

- 界面极简、扁平、紧凑。优先原生实现，不加兜底、兼容层或多余说明。
- 左侧与标题栏标签共用文档和会话模型，右侧显示目录。默认高亮为低饱和浅粉色。
- 按控件实际外观解析共享主题色。所有预设、明暗和自定义背景实时生效，检查文字、图标、边框、背景及编辑中的输入框。
- 使用 justfile。核心状态和持久化变更加测试，日常只跑 `swift test --filter …`。优先用 `~/Downloads` 的真实 PDF。
- 后台测试，UI 改完用 Kaede CLI 将开发版预览放在工作区 4，保留用户原来的工作区与焦点。按 [serein-kaede](.agents/skills/serein-kaede/SKILL.md) 操作。
- 新增功能、调整界面或改变用户操作流程时，用 HTML 逐项展示实际效果。界面使用运行截图或交互预览，流程展示关键步骤和结果。预览放在项目的 `.tmp/` 下，回复中附可直接打开的链接，有图形环境时主动打开。
- 仅合并、打标签、发布版本，或只改文档、配置和内部实现且不涉及上述变化时，用文字说明结果，无需 HTML。发布时直接给出版本号、发布页、下载链接和验证结果。
- 指定应用打开 PDF 用 `open -a <app> <pdf>`，不用 `open -n`。未经要求不用 computer-use。
- 临时文件放 `.tmp/`。仅按要求提交，提交前同步相关文档、变更日志和配置默认值。运行配置在 `~/Library/Application Support/Serein/config.toml`。

## 记录

- [TASKS.md](TASKS.md) 记待办，[REVIEW.md](REVIEW.md) 记技术债。已完成项留在 [归档](docs/archive/)，含[主题方案](docs/archive/theme-presets-plan.md)。
- 问题复发时对照旧修复，记录新触发条件、入口和回归测试。PDF 链接参照[回归记录](docs/reference-link-regressions.md)，分别查目标解析、分栏几何、导航和历史。

## 发布

1. 更新版本、构建号和日志。跑一次 `just test`，确认 XCTest 和 Swift Testing 都有通过摘要。
2. `just build` 仅用于发布验证。用 `just dmg` 打包，检查版本、构建号和签名，挂载复核包内应用。
3. 本地通过后再创建并推送标签。保留 GitHub 发布测试。失败时查日志、本地复现并验证修复后重试，代码有改动则重新打包核验。
4. 发布后下载公开 DMG，核对校验和、版本和签名。按要求安装和启动。
