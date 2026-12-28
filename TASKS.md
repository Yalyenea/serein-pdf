# TASKS

[PROJECT.md](PROJECT.md) 的执行清单。  
**只跟踪未完成项。** 已完成里程碑细项与 UAT 历史见 [docs/archive/TASKS-completed-milestones-20260805.md](docs/archive/TASKS-completed-milestones-20260805.md)；产品常量与快捷键以 [PROJECT.md](PROJECT.md) 为准；债项权威见 [REVIEW.md](REVIEW.md)。

## 1. 执行规则

- 开启里程碑前确认依赖任务已完成。
- 每完成一个可见功能立即补最小验证。
- 状态管理落在 `DocumentStore` / `DocumentSession`,不散到视图层。
- 垂直 tab 与水平 titlebar tab 共享同一套命令与状态模型。
- UI 决策守"极简、扁平、紧凑",不增无必要控件。
- 产品常量 / 快捷键 / 语义边界不在此重复，改 [PROJECT.md](PROJECT.md)。

## 2. 进度一览

| 范围 | 状态 |
|---|---|
| M1–M10.x / M13 / M14 / M15 | ✅ 见 archive + CHANGELOG |
| M11 扩展生态（预研） | 未开始 |
| M12 Backlog 体验分流 | 空窗 010–014 ✅（其余暂缓项有触发条件再开） |
| M13.1 网站后续完善 | 待办 |
| 多主题预设与自定义背景 | ✅ · 17 浅色 / 28 深色；见 CHANGELOG |
| REVIEW 5.1 近期债 | ✅ |
| REVIEW 5.2 中期重构 | ✅（S1 / S2 / S3 / C1 / P1 / H2 已收口） |
| 阅读跳转 / CI 侧栏 layout | ✅（已合 main） |
| 阅读功能 71–83 | 已确认范围 ✅；72 暂缓，81 沿用现有能力；见 [完成记录](docs/archive/reader-workspaces-71-83-20260922.md) |
| PDF 编辑、页面管理与 Liquid Glass | ✅ [功能清单及审阅修正](docs/archive/pdf-tools-and-glass-20261228.md) |
| 高亮与批注配色 | ✅ [完成清单、审查与实测](docs/archive/highlight-palette-review-20261228.md) |

## 3. 下一步勾选

权威债项细节见 [REVIEW.md](REVIEW.md)。本节只跟踪执行勾选。

### 3.1 中期重构（REVIEW 5.2）

- [x] S1 拆 `AppDelegate`
- [x] S3 拆 `ReaderViewController`（PDFView / navigation & history / scale & viewport / overview & input）
- [x] S2 拆 `DocumentStore`（windows & tabs / annotations / persistence）
- [x] C1 根治：`[shortcuts]` 由 `ShortcutCommand.allCases` 单源驱动

### 3.2 产品候选（REVIEW 5.3）

- [ ] 点选笔记 / sticky note（无选区 `M`）
- [ ] Caret 插入标记（插入内容写在评论里）
- [ ] Squiggly 强调线

### 3.3 里程碑待办

#### M11 扩展生态（预研）

- [ ] `M11-001` 扩展机制 RFC：`docs/extensions-rfc.md` 列选型（进程内 Swift 插件 / URL scheme / 外部 CLI / WebKit 壳）
- [ ] `M11-002` PoC：若决策继续，选一条路径把「导出高亮」重写为插件
- [ ] `M11-003` Serein Extension API 草稿
- [ ] `M11-004` 若推迟，在 RFC 写清「为什么现在不做」

#### M12 暂缓（有触发条件再开）

- [ ] `M12-D002` Pages 缩略图滑动渲染：仅当大 PDF 可复现卡顿 / 白屏 / 错序后再做
- [ ] `M12-D003` Zed / VS Code / LaTeX / Typst SyncTeX：先 RFC
- [ ] `M12-D004` 双屏同步滚动：分屏 / comparison 手测稳定后再做
- [ ] `M12-D005` Finder 外部 rename 自动跟路径

#### M13.1 网站后续

- [ ] PDF 演示：暂缓，待明确需要时补充。

#### 阅读模式暂缓

- [ ] 需求 72 双栏阅读模式：具体交互尚未确定，待确认后再开发。

### 3.4 手测未覆盖

- [ ] `UAT-59` 评论面板：打开后直接输入；点击阅读区或切换应用时关闭，键盘焦点正确返回阅读器（自动化测试进程未获前台焦点，待实机确认）
- [ ] `UAT-36` 扩展机制 RFC 存在并评审（M11）
- [ ] `UAT-53` 两窗：Window 菜单 + 垂直 / 标题栏 tab 拖拽移 PDF；页码 / 缩放 / dirty / 激活不丢
- [ ] `UAT-54` 热重载：PDFView 已翻页、store 尚未 page-change 时覆盖编译，仍停实时页；新文件页数缩短落末页
- [ ] `UAT-55` 实机重启后确认打开的窗口、嵌套分屏、局部比例、焦点与各区页内位置；布局持久化与真实 PDF 四区切换已通过自动化验证
- [ ] `UAT-56` 文档侧栏空白拖窗；tab / 跨窗拖拽 / close / scroll / divider 不受影响
- [ ] `UAT-57` 左物理 `Cmd+1/2/3` 前三 tab；右物理 `Cmd+1/2/3/4` 四种原有阅读模式
- [ ] `UAT-58` 新增书籍模式且原双页模式行为不变：居中封面、后续左右 spread、封面与末尾孤页尺寸稳定；Fit Width 按实际 spread 完整放下、保留紧凑安全边距并双轴居中，手动缩小到完整可见时仍居中；普通状态每个横向手势翻一组，Continuous Turn 可持续逐组翻页；缩放后先惯性平移到边缘，反向翻页落在上一 spread 右端，翻页后的惯性不连跳；`C` 在当前布局内切换连续状态；`H` / `←` 与 `L` / `→` 左右翻页
- [ ] Apple 翻译实机：首次语言模型下载、实际翻译与系统错误提示；原选区绑定、语言切换、取消、重复写入、共享撤销和保存已通过自动化验证

## 4. 归档索引

| 文档 | 内容 |
|---|---|
| [docs/archive/TASKS-completed-milestones-20260805.md](docs/archive/TASKS-completed-milestones-20260805.md) | M7–M15 完成细项、已通过 UAT、产品常量旧副本 |
| [docs/archive/REVIEW-full-20260610.md](docs/archive/REVIEW-full-20260610.md) | 完整评审（亮点 + 已完成 5.1） |
| [docs/archive/reader-workspaces-71-83-20260922.md](docs/archive/reader-workspaces-71-83-20260922.md) | 工作区、嵌套分屏与阅读功能完成范围、验证及暂缓项 |
| [CHANGELOG.md](CHANGELOG.md) | 用户可见变更史 |
| git history | 实现细节的权威来源 |
