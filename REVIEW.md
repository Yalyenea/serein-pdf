# Serein 工程债与改进路线

> 活文档：只保留**未完成**短板与路线。  
> 完整评审原文（产品/实现亮点、§5.1 完成记录、规模快照）见 [docs/archive/REVIEW-full-20260610.md](docs/archive/REVIEW-full-20260610.md)。  
> 执行勾选同步 [TASKS.md](TASKS.md)。

**状态：** `✅` 已实现 · `◐` 部分缓解 · `[ ]` 未实现

## 1. 已收口（摘要）

| 批次 | 状态 | 说明 |
|---|---|---|
| §5.1 近期债（2026-07-10） | ✅ | C1/C2/C3/C5/C6、P1 部分、P2、P5；分支 `fix/review-near-term-A-20260710` |
| 导航历史 / 阅读位边界（2026-08） | ✅ | pane-local `sessionID + ReadingPosition`；大纲/搜索/内链显式入栈；滚动与顺序翻页不灌栈 |
| CI 侧栏 layout | ✅ | preferred widths 不被程序化 toggle 写坏 |
| 搜索快照 / 主题并发 / OCR 移除（2026-08） | ✅ | 窗口级只读 `SearchSnapshot`；主题选择收进 `@MainActor ThemeManager`；扫描件不再走 OCR |
| 工作区 / 嵌套分屏 / 阅读导航（2026-09-22） | ✅ | 71–83 已确认范围与 846 项测试见 [完成记录](docs/archive/reader-workspaces-71-83-20260922.md)；72 暂缓，Apple 实际翻译待实机验证 |

细项与实现笔记见 archive 与 CHANGELOG。

## 2. 开放短板

### 2.1 结构

| # | 状态 | 问题 | 位置 | 影响 |
|---|---|---|---|---|
| S1 | ✅ | `AppDelegate` 已按职责拆分为 `AppDelegate` / `+Menus` / `+Palettes` / `+ExportAndShare`，统一错误弹窗 | `App/AppDelegate*.swift` | — |
| S2 | ✅ | `DocumentStore` 已拆分为核心 / `+WindowsAndTabs` / `+Annotations` / `+Persistence`；仅测试用 API 收口到 `#if DEBUG` | `Core/DocumentStore*.swift` | — |
| S3 | ✅ | `ReaderViewController` 已拆分为核心 / `ReaderPDFView` / `+NavigationAndHistory` / `+ScaleAndViewport` / `+OverviewAndInput`（批注交互此前已提取） | `UI/CenterReader/Reader*.swift` | — |
| S4 | ✅ | 各启动器共用 `CompactPalettePanel`（含统一居中/顶部定位）/ `CompactPaletteRowView` / `KeyForwardingTableView` | `UI/Shared/CompactPalette.swift` | — |

### 2.2 性能

| # | 状态 | 问题 | 位置 | 影响 |
|---|---|---|---|---|
| P1 | ✅ | 生产环境 `DocumentStore` 开启 0.15s 延迟快照合并，退出/关窗同步 flush；侧栏宽度拖动即时调度持久化 | `Core/DocumentStore+Persistence.swift` / `ReadingStateStore.swift` | — |

### 2.3 正确性 / 工程

| # | 状态 | 问题 | 位置 | 影响 |
|---|---|---|---|---|
| C1 | ✅ | `[shortcuts]` 的默认模板、渲染、`requiredKeys` 与解析统一由 `ShortcutCommand.allCases` 单源驱动 | `Core/AppConfiguration.swift` | — |
| H2 | ✅ | `controller(for:)` 改为经 `window.windowController` O(1) 查找 | `App/AppDelegate.swift` | — |

## 3. 改进路线（开放项）

### 3.1 中期重构（已完成）

- [x] **S1** 拆 `AppDelegate` → `+Menus` / `+Palettes` / `+ExportAndShare`
- [x] **S3** 拆 `ReaderViewController` → `ReaderPDFView` / `+NavigationAndHistory` / `+ScaleAndViewport` / `+OverviewAndInput`
- [x] **S2** 拆 `DocumentStore` → `+WindowsAndTabs` / `+Annotations` / `+Persistence`
- [x] **C1 根治** `[shortcuts]` 由 `ShortcutCommand.allCases` 单源驱动生成模板、渲染、`requiredKeys` 与解析
- [x] **P1 余量** 生产环境 workspace 持久化快照延迟合并 + `flushPersistence()` 同步落盘

### 3.2 产品候选（增量小、复用现有管线）

适合阅读批注、且不必先做页面级编辑器的增量:

- [ ] **点选笔记 / sticky note**：无选区时 `M` 在点击处放一条 `/Text` 笔记,仍走现有评论卡与右栏流
- [ ] **Caret 插入标记**：在光标/点击处标「此处应插入」,插入内容写在评论里,导出为 snippet + comment;不要先做可见的 FreeText 叠字
- [ ] **Squiggly**：第三种强调线,复用 highlight/underline 管线

不做(或明显更重):页面上直接插入可见正文(FreeText)、图章、方框/圆、把演示笔墨写入 PDF。这些会破坏沉浸阅读,并接近 PDF 编辑器。

### 3.3 承接里程碑

- [ ] **M11** 扩展生态预研 + 最小 PoC
- [ ] **M12-010~014** 空窗体验收尾

## 4. 阅读指引

| 需求 | 去哪 |
|---|---|
| 产品原则 / 快捷键 / 数据模型 | [PROJECT.md](PROJECT.md) |
| 勾选执行 | [TASKS.md](TASKS.md) |
| 为什么某设计存在（亮点笔记） | [docs/archive/REVIEW-full-20260610.md](docs/archive/REVIEW-full-20260610.md) |
| 用户可见变更 | [CHANGELOG.md](CHANGELOG.md) |
