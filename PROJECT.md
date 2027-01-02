# Serein · PDF and EPUB Reader for macOS

面向 macOS 的原生 PDF 与 EPUB 阅读器。文档标签可放在侧栏或标题栏，导航栏可放在任一侧，阅读区支持嵌套分屏与多窗口。

## 1. 产品原则

1. 文档栏管理打开的 PDF 和 EPUB。导航栏提供目录与搜索，PDF 另有页面与批注。默认文档栏在左，导航栏在右。
2. tab 形态可切换,垂直与水平模式共享同一套文档模型。
3. 每个窗口独立保存标签方向、导航栏位置、上下排列偏好和两栏显隐。
4. 视觉极简扁平紧凑,避免厚重装饰、强阴影、松散间距。
5. 高频操作键盘驱动。
6. 不引入 fallback、兜底逻辑、不必要兼容层。

## 2. 范围

### 2.1 V1 涵盖

支持无 DRM 的可重排 EPUB 2 / 3，读取 XHTML 正文、基础样式、本地图片、目录和书内链接。字号、分节跳转、选区翻译、跨文档查找、分屏对照和阅读位置恢复与现有阅读器共用入口。PDF 编辑、批注、连续阅读组和文件夹资料库仍限 PDF。

文档管理 / 空白标签页 / PDF 库文件夹 / 阅读(单页·双页·书籍、适应宽度、缩放、翻页、鼠标跟随聚焦)/ PDF 外部编译热重载 / 多 PDF 连续阅读 / 当前 PDF 路径复制 / 当前页复制为图片 / 选区文字、当前页图片与当前 PDF 发送到 Codex / `serein://open?file=…` 本地 PDF 深链 / Reveal in Finder / Open With 系统阅读器 / Outline / Search / 会话恢复 / 当前文档与跨打开文档搜索 / 文本高亮、下划线与删除线 / 批注评论 / 删除批注 / 手动 & 自动保存 / 批注导出(Markdown / Plain / JSON) / 系统 Share / Clean Copy 导出 / 深色主题 / 反色夜间 / 配置化快捷键 / 设置窗口 / 侧栏独立显隐 / 全览 grid / show all tabs / 历史前进后退 / 重开最近关闭 / find bar / 跳转页 / Vim 翻页 / 批注撤销(50 步) / 同窗分屏 / 多窗口恢复 / macOS 原生绿灯窗口管理。

多窗口与完整分屏恢复 / 有界多页链接预览 / Apple 选区翻译与译文注释 / 目录位置跟随与快速搜索 / 窗口内 MRU 切换 / 定向分屏 / 每区页码与就地跳页。Apple 翻译要求 macOS 15+，应用最低版本仍为 macOS 14；论文页内双栏阅读模式（需求 72）暂缓。

支持在页面上添加和修改文字框、图片、手写签名、矢量形状和笔迹，整理、提取、插入页面，合并多份文件及导出可编辑、固定批注与纯净副本。原有正文保持不变。操作和配置示例见 [使用指南](docs/guide.md)。

### 2.2 V1 明确不做

- 自研 PDF 渲染器(直接 `PDFKit`)
- EPUB 固定版式、脚本执行、完整 CSS 排版与 DRM 解密
- 文件树 / Finder 式侧栏
- 云同步 / 书签库 / 知识库
- 完美夜间模式 / 复杂微动效

## 3. 技术架构

### 3.1 选型

| 层级 | 选择 |
|---|---|
| 语言 | Swift |
| UI | AppKit(主阅读窗口)|
| PDF | PDFKit |
| EPUB | 独立的 `SereinEPUB` 模块解析书籍，AppKit 与 TextKit 2 排版，不引入 WebView |
| 目录树 | NSOutlineView |
| 布局 | NSSplitViewController |
| 窗口样式 | 原生标题栏 + 顶部 `NSTitlebarAccessoryViewController`，承载侧栏按钮与水平 tabs |

### 3.2 架构图

```mermaid
flowchart LR
    A["AppDelegate"] --> B["MainWindowController * N"]
    B --> C["SplitViewController"]
    C --> D["VerticalTabsViewController"]
    C --> E["ReaderWorkspaceViewController"]
    C --> F["RightSidebarViewController"]
    C --> G["TitlebarTabsController"]
    E --> E2["NSSplitView + ReaderSplitHostView tree"]
    E2 --> E1["ReaderViewController per pane"]
    E --> E3["FloatingOutlineViewController"]
    F --> F1["OutlineViewController"]
    F --> F2["PDFThumbnailView (Pages)"]
    F --> F3["SearchResultsViewController"]
    F --> F4["AnnotationsViewController"]
    D --> H["DocumentStore"]
    E --> H
    F --> H
    G --> H
    H --> I["DocumentSession"]
    H --> J["WindowWorkspace"]
    J --> J1["ReaderLayoutGroup"]
    E1 --> K["PDFView / lazy PDFDocument"]
    E1 --> R["EPUBReader / TextKit 2"]
    R --> S["EPUBPublication / SereinEPUB"]
    E1 --> L["HighlightService + Undo"]
    E1 --> M["ThemeManager"]
    E1 --> P["ReadingFocusOverlayView"]
    H --> N["ReadingStateStore"]
    H --> O["RecentFilesStore"]
```

### 3.3 关键设计决策

| 决策 | 结论 |
|---|---|
| 多文档管理 | `DocumentStore` 持有多个 `DocumentSession` |
| 多窗口管理 | 每个窗口独立维护标签、搜索、分屏和阅读位置，支持合并窗口与跨窗口移动文档。退出时保存仍打开的窗口。关闭其他窗口时释放不再使用的文档，不保存窗口历史。 |
| 侧栏布局 | `SidebarArrangement` 根据窗口偏好分配文档栏与导航栏。垂直标签默认在导航栏对侧，也可在同侧上方。水平标签保留上下排列偏好，切回垂直标签时恢复。 |
| 中栏承载 | `ReaderWorkspaceViewController` 按稳定 pane ID 管理动态 Reader,以 `NSSplitView` + `ReaderSplitHostView` 递归呈现分屏树 |
| 目录来源 | PDF 按需读取 `PDFDocument.outlineRoot`。EPUB 读取 NAV 或 NCX，映射为相同的 `OutlineNode`，目标指向分节和锚点。 |
| EPUB 资源 | 仅 EPUB 会话创建电子书状态。可见窗格共享书籍与相同章节的读取任务。最后一个窗格移除后释放归档和正文。跨文档搜索使用独立的可取消任务，不创建阅读视图。 |
| 阅读位置 | `ReadingLocation` 保持原有 PDF 页码与坐标编码。EPUB 使用分节索引和规范化正文的 UTF-16 偏移，搜索、目录与导航历史共用坐标。 |
| 搜索预览 | find bar 只负责输入 / scope / 大小写 / 全词 / 导航,命中列表放在导航栏。首次提交非空搜索时记录原面板和显隐状态，结束搜索或切换标签时恢复。用户主动切换面板或显隐时以新选择为准；搜索条仅显示时约束为阅读区宽度，隐藏时不参与阅读区最小宽度计算 |
| 搜索范围 | `This Document` / `All Open` 覆盖当前文档或当前窗口的 PDF 与 EPUB 标签。优先聚焦已显示结果的窗格。侧栏按分组标题位置读取 `SearchSnapshot`，不为每条命中重复建立行数据。 |
| 多 PDF 连续阅读 | 窗口内连续组保存有序 session IDs;不合成虚拟 PDF,只在页边界切换到组内相邻 PDF |
| PDF 热重载 | `DocumentStore` 通过文件 / 目录事件监听已打开 PDF,空闲时不轮询;原地写入只检查对应文件,原子替换及目录重建后重新绑定监听;只重载 clean sessions,优先恢复 PDFView 实时页码;dirty 批注会话保持内存状态 |
| PDF 库 | 配置保存库文件夹路径;首次打开库时递归扫描 PDF,建立轻量 root / folder / search 索引并缓存,用轻量搜索面板打开目标文件 |
| 批注存储 | Serein 多行 highlight / underline / strikeout 仅以 UUID `userName` 组成 group,共享评论仅写入首条批注的标准 `/Contents`,显示一个评论图标;打开旧文件时合并组内相同评论,保留不同内容及外部批注;外部 PDF 批注按 `/NM` 独立识别,避免同作者批注误合并;dirty 后 `Cmd+S` 或自动保存策略触发时写回源 PDF |
| 批注摘要 | 只使用 PDFKit 文本层生成 snippet；无文本层时显示 `Untitled Highlight`，不做 OCR / 页面栅格化 |
| 评论交互 | 有评论的高亮 / 下划线 / 删除线 hover 延迟显示预览(无评论不弹;导航栏同条已选中时抑制);预览与编辑共用批注旁的无边框 `NSPanel`,单击图标或预览原地编辑,保持宽度与靠近图标的一角,避开图标;鼠标跨入卡片有 150ms 宽限,编辑时移出不关闭;双击批注 / `M` / 右键也可编辑,不强制打开导航栏;应用接管批注点击与右键,不打开 PDFKit 黄色编辑器;评论标记为高亮色小圆点,放在命中旁的空白处(优先行右 / 页边,避开正文与其它标记),并隐藏 PDFKit 原生编号角标;卡片采用 6pt 圆角与紧凑底边距,空评论最小输入高度 20pt,长评论随内容增高并在上限后滚动;底部右侧显示 `Save ⌘↩`,Esc 保留取消操作但不显示提示;卡片随主题刷新;导航栏为全高评论流,摘要最多 4 行、评论最多 8 行,轻选中态 + 细色条,不自动选中首条,支持行内编辑、右键改色 / 删除 / 复制,跳转用短时 pulse 而非虚线选区 |
| 高亮颜色 | 常用六色初始为浅粉、鹅黄、薄荷绿、晴蓝、藤紫和杏橙。预设根据控件外观解析，用户色保留 6 位 sRGB。正文高亮使用 44% 不透明度，划线使用实色。所有窗口、分屏和下一次启动共用上次选择。已有标记保持原色。 |
| 系统文档集成 | 成功打开真实 PDF 后同步 `NSDocumentController` recent documents;Dock 菜单提供新窗口 / 打开…入口,最近文档由系统自动追加;主窗口 `representedURL` / `representedFilename` 跟随当前 active PDF;`serein://open?file=<encoded file URL>` 仅接收单个本地可读 PDF 并复用同一打开管线 |
| Codex 交接 | `Ctrl+Cmd+C` 按上下文发送:有选区时通过 `codex://new?prompt=…` 预填新任务,无选区时导出当前页临时 PNG;`Ctrl+Cmd+Shift+C` 使用原 PDF;文件通过 macOS 打开事件交给 `com.openai.codex`;Settings 可关闭整个集成;不传 workspace `path`,Codex 客户端可能自行把文件父目录作为 workspace |
| 外部应用 | `Reveal in Finder` 与 `Open With` 保持独立;File 菜单和两种 tab 右键菜单按系统适配顺序动态列出已安装 PDF 应用,对 dirty PDF 先执行保存确认 |
| 重复打开 | 同一窗口复用已有 PDF 标签。不同窗口可打开同一文件，阅读状态独立，底层 PDF 与批注共享。 |
| 自动保存 | 默认 `10 min`,可设 `never` |
| 分屏恢复 | 新窗口空白;应用重启时恢复布局树、各节点方向 / 比例、焦点及各区阅读状态;临时放大不改变保存的布局 |
| 分屏方向 | `ReaderLayoutNode` 可递归组合左右 `sideBySide` / 上下 `stacked`,支持四宫格及更多阅读区;新增后每区至少 320 × 160 pt,不设固定屏数上限 |
| 分屏组 | 分屏时单击 PDF 标签，已显示的文档聚焦对应窗格，其他文档替换焦点窗格。同一 PDF 占多个窗格时优先保留当前焦点。单屏时仍可通过标签恢复已有分屏组。Option 单击标签始终新增阅读区 |
| 同 PDF 对比 | 每个 pane 使用独立阅读 session,共享源 PDF、批注与撤销,独立页码 / 缩放;内部阅读 session 随布局持久化,通过所属公开 tab 出现在 MRU 与文档切换中;从列表分屏时继承源窗口最近阅读组内该 PDF 的焦点阅读区或首个对应阅读区,显式指定的阅读区与链接位置优先 |
| 状态持有 | 各阅读 session 保存页码 / 缩放 / Lock,同文件共享文档 owner 的 dirty / undo;搜索结果是窗口级 `SearchSnapshot`;live `PDFDocument` 由 `DocumentStore` 小容量 LRU 按需持有;窗口、标签和分屏组状态保存在 `WindowWorkspace` |
| 阅读聚焦 | `ReadingFocusOverlayView` 只绘制一个 even-odd 圆角镂空遮罩与轻量边缘阴影,不接管 PDF hit-test;默认宽高来自 config,`Option+F` 只覆盖当前窗口并同步所有 pane |
| 选区翻译 | 按 `T` 打开 Apple 翻译窗口，自动识别中英文，支持反转翻译方向。英文单词显示系统词典摘要和发音按钮左侧的音标，支持编号、前置词性与返回单词原形的词条。词性和释义共用基线，词条不单独滚动，长句译文可滚动。点「加入批注」用上次选色在原 PDF 的选区上新建高亮与译文评论。同一结果只写一次，保留已有批注并沿用撤销和保存操作。 |
| 目录跟随 | 侧栏与浮动目录共用 `OutlineLocationResolver`,按焦点阅读区顶部的页码与页内坐标确定章节;展开祖先并最小滚动保持可见,手动浏览 / 搜索时暂停 |
| 页码显示 | 每个阅读区显示实际页序或双页范围,在原有宽度内点击输入页码跳页;`reader.show_page_counter` 默认开启,Settings 切换后立即更新全部页码控件,隐藏时结束编辑 |
| 文本点选 | 单击设置起点，`Shift` + 单击选择到终点，支持反向、跨页和行首尾空白；连续 `Shift` + 单击调整终点。起点按阅读区独立保存，切换文档或移出窗口时清除。双击公式选中整式，双击普通文字仍按词选择。 |
| 公式选区与复制 | `MathPDFSelection` 按页面布局处理分栏、跨页拖选与公式高亮。`DocumentStore` 持有共享的 `MathPageCache`。复制时在本机根据 PDF 标签、字形和排版重建 LaTeX，保留正文与不确定的片段，遵守文档复制权限。 |
| 演示工具 | 演示模式提供指针、临时笔与激光;墨迹按 PDF 页坐标保存在当前阅读区,翻页保留并随页面定位,各窗口独立,退出演示或切换文档时清空,不写入 PDF;底部工具栏可固定或自动隐藏 |
| 全览网格 | 进入时临时隐藏侧栏和标题栏标签，保留窗口偏好，将当前页定位到视野内。圆点标记原阅读页，细框标记选中页。缩略图和空格预览使用正文的主题滤镜，页码位于纸面下方。自动布局优先整份显示，页宽不足 105 pt 时改用纵向滚动，隐藏滚动条。手动页宽随阅读状态保存到 `overviewPageWidth`，未设置时自动排版。 |
| 全览过渡 | 在侧栏收起前记录页面的窗口坐标，按重排后的页面位置计算缩放和平移。进出过渡为 360 ms，开启系统「减少动态效果」时跳过。退出时先恢复原阅读位置，确认跳页才记录导航历史。 |
| 全览性能 | `OverviewGridView` 只为可视区及前后各一屏创建缩略图。后台最多同时渲染两页，长边上限 1200 像素，空格预览优先。`NSCache` 按字节成本回收，远端页释放位图，退出全览时清空缓存、取消排队任务并释放文档和渲染结果。导航栏 Pages 仅在面板可见时绑定 PDFView，原地整理和撤销后重新绑定缩略图。合并窗口与全览共用缩略图请求逻辑，输入页码后等 120 ms 再请求缩略图。 |
| 书籍阅读 | 新增 `book` / `bookContinuous`,与既有 `twoUp` / `twoUpContinuous` 并存;两个书籍状态复用横向 `PDFView.twoUp + displaysAsBook` 布局,封面单页,后续按左右 spread 配对;封面与末尾孤页保留空槽以稳定页面尺寸;Fit Width 按实际页面框与固定安全边距同时约束宽高,手动缩小后只要完整可见也保持双轴居中;Continuous Turn 允许持续手势逐 spread 翻页 |
| 空窗策略 | 无标签时隐藏两侧栏和标题栏工具，显示与空白标签页相同的字标和文件入口。打开标签后恢复布局偏好。 |
| 导航栏无文档态 | 无文档或空白标签页时隐藏模式按钮与内容。无批注时列表留空。保留搜索无结果和打开失败的反馈。 |
| 侧栏外观 | 文档栏、导航栏与阅读区共用主题背景。可选玻璃材质覆盖窗口与侧栏，PDF 保留独立纸面色。文档侧栏空白处可拖动窗口。 |
| 高亮撤销 | 同一 PDF 的窗口 / pane 共享 undo 与 redo,撤销栈上限 50 |
| 视图层订阅 | 通过 `Notification.Name.documentStoreDidChange` 与 `PDFViewPageChanged`,视图层不持业务状态 |

## 4. UI 与交互

菜单栏在 File 后提供独立的 Recent（最近）菜单，展示原 File → Open Recent 的最近文件列表。移除 Edit（编辑）菜单，保留剪切、复制、粘贴与全选快捷键。顶层「工具」菜单直接列出编辑工具、框选复制、工具栏显示与停靠选项，并提供「自定义工具与菜单…」入口。「文件」菜单直接列出两项 Codex 操作，关闭集成后隐藏。

锁定提供未锁定、当前 PDF、全局三种状态。`L` 选择当前 PDF 锁定，`Shift+L` 选择全局锁定；按另一种快捷键切换范围，重复按当前范围的快捷键解锁。切换全局锁定时清除当前 PDF 的局部锁，避免解锁后仍有另一层锁定；其他 PDF 的独立锁保留。`reader.global_horizontal_pan_lock` 保存全局开关，应用于所有窗口及后续打开的 PDF；书籍模式不启用锁定。View 菜单、命令面板和快捷键设置共用这些操作。

Settings → Reading 提供 `Auto lock after fit text width`，配置为 `reader.auto_lock_after_fit_text_width`，默认关闭。开启后，进入文本宽度适配时锁定，切换到其他缩放模式时解锁；设置切换立即应用于已处于文本适配的文档。`L` 手动解锁后，换页或阅读区尺寸变化时保持解锁，并保存该状态；全局 Lock 继续独立生效，书籍模式不启用锁定。相关验证通过 157 项 XCTest 与 36 项 Swift Testing，覆盖配置持久化、模式切换、手动解锁、全局锁及中英文设置布局。

### 4.1 信息架构

无缝页面：`Cmd+Option+P`、View 菜单与 Settings → Reading 切换页间空隙，`reader.seamless_pages` 默认关闭；切换保留阅读位置与缩放。滚动边界贴合首尾纸面；单页与双页连续模式保留系统惯性减速。Settings 的 Scroll Speed 调整连续模式滚动速度，`reader.scroll_speed` 范围为 0.5–3.0，默认 1.0；手指拖动与惯性阶段使用相同倍率，设置立即生效。

| 区域 | 职责 | 边界 |
|---|---|---|
| 文档栏 Vertical Tabs | 当前窗口的文档标签 | 悬停标签显示完整文件名，空白区域可拖动窗口。收起后悬停按钮 320 ms 可临时查看，移出、切换文档或窗口失焦时收起，不调整 PDF 视口。 |
| 标题栏 Horizontal Tabs | 当前窗口的文档标签 | 顶栏高 36 pt，仅显示导航栏开关。标签溢出时在可滚动的边缘渐隐，出现可按标题筛选的下拉列表。 |
| 中栏 Reader Workspace | PDF 渲染、选择、find bar、批注、全览、嵌套分屏 | pane 数量由最小可读尺寸限制;右下角常驻实际页序 / 双页范围与总页数,点击就地输入跳页;正文可打开链接预览、翻译和评论小窗;分屏时切换 PDF 标签保留布局,`Option` 激活新增阅读区;导航栏未显示 Outline 且当前 PDF 有目录时,阅读区靠近导航栏的一侧显示浮动目录轨,hover 或 `O` 展开;内容超出高度上限后内部滚动,目录内滚动及边缘滑动不影响正文,拖动上下边缘调整高度不触发 PDF reflow |
| 导航栏 Sidebar | Outline / Pages / Search / Annotations（顶部图标切换） | Annotations 为全高紧凑评论流(仅页 section + 原文 / 评论,无时间戳,无横向滑动);连续阅读时 Outline 按 PDF 分组连续显示;长目录标题自动换行且 pane 保持紧凑、无水平滑动;侧栏与浮动目录共用单行搜索与折叠按钮,无顶部标题、底部页码和页脚留白;悬停浮动目录可固定，切换时保留筛选、折叠、选中与滚动位置。目录树支持筛选与一键折叠 / 展开;搜索预览与命中列表放在导航栏,链接 / 翻译 / 批注使用阅读区小窗,非 Outline 态可展开浮动目录 |

### 4.2 视觉规范

- 紧凑布局,轻量圆角,无厚重阴影
- 分屏时，垂直和水平标签栏及 `Ctrl+Tab` 切换栏按布局树顺序显示从 1 开始的无框等宽窗格编号，焦点编号半粗突出；同一 PDF 的多个编号以中点连接（如 `1·2`）。阅读区右下角页码旁以细竖线分隔显示当前窗格编号。上下分屏的页码与浮动目录轨相交时向左避让。
- 分屏时，Comfortable 为每个阅读区独立应用 10 pt 圆角，窗格间保留 4 pt 透明间距。Compact 保持贴边，使用 1 pt 分隔线。嵌套分屏的最小尺寸、分隔条拖动和方向键聚焦均按当前间距计算。
- 分屏增删、移动、均分、放大和恢复时，先确定最终布局和阅读位置，再用图层做短距离平移、等比缩放与淡入淡出。拖动分隔条时实时调整，开启系统「减少动态效果」时跳过过渡。退出同一 PDF 的对照阅读时保留焦点窗格的位置，关闭窗格则保留剩余窗格的位置。
- 焦点阅读区底部居中显示一条 24 × 3 pt 短线，随主题刷新，不拦截鼠标操作。切换焦点不改变窗格边框。单屏、临时放大和演示模式隐藏短线。
- 每个阅读区的右下角状态栏将锁放在页码左侧，用细线分隔。轮廓锁表示当前 PDF 锁定，实心锁表示全局锁定。隐藏页码时仍可单独显示锁。图标随主题刷新，保留无障碍标签，不显示悬停提示。
- 常规侧栏平铺嵌入，最多保留一条淡分割线。浮动目录收起时只显示章节短线，背景透明、无边框。展开后与侧栏共用目录行和 13 pt 下划线式搜索框。开启 Liquid Glass 时仅展开面板使用玻璃材质，关闭时使用主题窗口底色和细描边。
- 按钮 / tab 视觉重量轻,突出选中态
- 侧栏开关跟随各自的位置，右键可切换标签方向、移动侧栏或选择导航面板。导航工具与窗口按钮同排。左侧空间不足、全屏或上下排列时，工具移入导航栏。演示模式隐藏标题栏附件。
- 垂直标签模式下，收起任一侧栏或两侧栏时，窗口控件悬浮在 PDF 上方。阅读区保持贴顶或舒适模式的 4 pt 留白，控件之间的空白处仍可操作 PDF。横向标签与窗口控件共用一行。
- 垂直标签行高 30 pt，标签字号 13 pt。水平标签按标题宽度排列，空间不足时按整项分配宽度并支持滚动。当前、悬停或编辑中的标签显示关闭按钮。
- 切换标签方向时，可见标签移至新位置。开合侧栏时保持阅读位置。展开侧栏需要缩小页面时，按各阅读区的目标宽度提前准备 PDF。动画期间只在呈现层预览缩放，随视口变窄重新居中，避免 PDFKit 裁掉页眉和右侧正文。结束后按实际视口校准缩放并保存阅读状态。支持反向切换和系统减少动态效果设置。
- 主阅读区隐藏浮动横向滚动条，保留横向平移和水平锁定。开合侧栏时隐藏浮动竖向滚动条，首次上下滚动时恢复显示并记录阅读位置。系统使用占位滚动条时保留两条滚动条。
- 外观配置拆为 `Mode` + `Light Theme` + `Dark Theme`,默认 `system + normal + rose_pine_moon`
- `system` 跟随 macOS 明暗切换，阅读区、PDF 页边与侧栏背景按各视图的有效外观自动刷新，包含自定义纸面 / 窗口颜色；保留当前页码与缩放，无需手动刷新或重新打开文档。
- 亮色 17 套、暗色 28 套，包含 Normal 与 Rosewash 对应变体；保留 `rose_pine_dawn` / `rose_pine_moon` 既有 ID，其余采用主题家族 ID
- Settings 在明暗主题旁分别提供 Page / Window 色井与重置按钮；纸面和窗口 / 侧栏背景独立覆盖、即时保存，切换主题保留覆盖。配置使用 `light_page_background` / `light_window_background` / `dark_page_background` / `dark_window_background`，值为 `#RRGGBB` 或空字符串（主题默认）；非法色值报错。自定义纸面按亮度选择黑字或深色映射，窗口文字按背景对比度调整，不修改 PDF 文件
- `rose_pine_dawn` 仅把 PDF 白底映射成接近 Obsidian 的暖纸色,保留正文与图表原色;侧栏使用不透明的扁平主题表面
- `rose_pine_moon` 把 PDF 白底 / 黑字映射到 Moon 纸面 / 正文端点,保留暖冷强调色方向,并用更深的侧栏底色建立层级
- 设置窗口默认 900 × 600 pt，最小 780 × 550 pt。左栏提供 General、Appearance、Reading、Layout、Tools & Menus、Library 和 Shortcuts。底色、文字颜色、选中态与输入控件随主窗口主题即时更新。
- Appearance 并排预览浅色与深色主题，点击样张或标题即可选择预设。Layout 可为当前窗口选择标签方向、导航栏位置和上下排列。两页的示意图同步显示布局、面板样式和玻璃效果。
- 阅读区和设置内容区共用全局 `layout.pane_style`，默认 `compact` 贴边，`comfortable` 使用 4 pt 留白和 10 pt 四角圆角。调整面板样式或玻璃效果时保留侧栏宽度输入框中的编辑内容。
- `layout.glass_enabled` 默认 `false`。macOS 26 及以上可独立启用玻璃效果，以 26 pt 高的玻璃选中背景替代水平标签的底线、垂直标签和设置分类的左侧线。
- 「工具与菜单」分别管理阅读、编辑、全部页面概览、整理页面 4 种工具栏和 14 种右键菜单。拖动排序、开关显隐、点击键位录制快捷键。恢复默认只还原当前列表的顺序和显隐。隐藏入口保留快捷键，操作仍受文档权限和当前选择限制。
- `[command_layout]` 按场景保存命令 ID 数组，顺序与设置列表一致。前缀 `-` 表示隐藏并保留位置，缺少的命令按默认顺序和显隐追加。重复或不属于该场景的命令会报错。默认列表见 `Core/CommandLayout.swift`。
- Library 为空时可直接添加文件夹，已有文件夹按名称和路径列出。Shortcuts 使用单行分组列表。Cmd+F 聚焦文字搜索，点击键盘图标后按键可匹配当前绑定和内置两段式命令，Esc 返回文字搜索。点击快捷键录制，右键可绑定 Esc。悬停显示清除按钮，仅修改过的绑定显示恢复按钮。
- 高亮模式提示使用轻量 inline 状态,不使用居中大块 badge
- 评论预览卡与导航栏评论行使用轻选中态、细色条和受限行数,避免永久详情编辑器挤占列表;预览卡按行 wrap(更宽上限),导航栏行内不重复 section 的 Page 文案
- 切换 PDF 后在阅读区顶部短暂显示当前文件名，可通过「设置 → 阅读」或 `reader.show_document_title_on_switch`（默认开启）关闭，关闭后立即隐藏已显示提示
- 阅读聚焦使用单一圆角矩形镂空与统一外围压暗,禁止多方向渐变拼接;轻描边 / 阴影只强化焦点边界,不得污染框内文字
- 空窗和空白标签页共用 `BlankPageView`。淡色 Baskerville 斜体字标下居中纵排「打开 PDF」「最近打开」与最近文件列表，快捷键用紧凑的系统符号；支持方向键选择和回车打开，悬停时文件名右侧显示简短所在目录，同名文件常显目录区分。最近记录跨窗口刷新，打开操作指向点击所在窗口。打开 PDF 或加载错误时隐藏空白页。
- 「设置 → 通用 → 空白页」对应 `[reader]` 下的 `show_blank_page_actions = true` 和 `blank_page_recent_count = 5`（滑块范围 0–20）。设为 0 或无记录时只显示打开入口。关闭开关恢复原来的大字标，保留条数和最近记录。
- 默认高亮色:偏轻、低饱和但清晰的粉色

Settings → General → Language 支持 Automatic / English / 中文。`appearance.language` 保存 `automatic`、`en` 或 `zh`。菜单、设置和阅读窗口随语言选择即时更新。

### 4.3 快捷键总表

配置文件:`~/Library/Application Support/Serein/config.toml` — schema 与默认值见 `Core/AppConfiguration.swift`;`access.root_bookmarks` 由 Serein 管理,默认用于跨重装保留 `/Users` 访问授权。`[updates]` 控制 GitHub Releases 自动更新(`auto_check` / 私有仓库所需的 `github_token`)。

启动检查发现新版时显示随主题与 Liquid Glass 刷新的非模态更新窗口，支持跳过当前版本。手动检查即使已是最新版也可查看发布亮点。下载支持进度、取消和重试，校验通过后关闭窗口会保留已下载 DMG 并在应用菜单提示安装，用户可稍后继续安装或主动丢弃。只有正常退出获准后才安装：退出前完成 `-noverify` 挂载、可写性校验与同目录暂存拷贝，随后通过 `POSIX_SPAWN_SETSID` 启动脱离进程组的轻量脚本在退出后原子替换并重启。Debug 版以 `SEREIN_BACKGROUND_PREVIEW=1` 启动时不抢焦点，并跳过启动更新检查。

发布流程把 `CHANGELOG.md` 中对应版本的内容写入 GitHub Release。用 `### What’s new` 与 `### 更新亮点` 分别列出英文和中文摘要，每条用加粗的功能名开头，紧跟操作方法。应用按界面语言展示至多 5 条，引用块作为升级提醒置顶。没有摘要的版本从各节首条提取亮点。

`Cmd+Shift+P` 打开命令面板。阅读窗口收到 `Cmd+K` 后等待第二段，超时 2 秒、按 Esc、点击鼠标或窗口失焦时取消。两组按键均保留。配置项只定义可选的单段入口，设为 `none` 不会移除内置两段式快捷键。

「快捷键」支持按命令、场景和按键搜索，也可用 `PDF Tools`、`PDF Toolbar` 查找工具和工具栏。新增 43 项可配置命令，其中 `open_pdf` 和 `find_in_document` 沿用 `⌘O` 和 `⌘F`，其余默认不额外绑定。复制选区和摘录保留原生 `⌘C`。命令面板按焦点窗口和当前模式筛选操作，记录打开时的阅读会话和指针位置。

**PDF 编辑与页面整理**
- `⌘E` 进入或退出编辑。可在阅读区右键切换工具，双击新增的文字继续输入，方向键微调位置。手写签名按需在本机保存。
- 文档栏和标题栏支持 `⌘` 点选、`⇧` 连选与 `⌘⇧` 追加范围。合并窗口按标签顺序载入所选 PDF，可调整顺序和页码范围，另存为新文件。
- 全览里用 `⌘` 或 `⇧` 点按缩略图进入多选，拖动重排，也可旋转、删除、提取、插入空白页或 PDF。页面整理沿用共享的撤销与重做记录。
- 在「工具」菜单、「设置 → 工具与菜单」或「设置 → 布局」调整工具栏。阅读工具栏额外提供默认隐藏的编辑工具，可按需开启。`layout.toolbar_visibility` 默认 `automatic`，在编辑或整理时显示，也可选 `always`、`hidden`。`layout.toolbar_position` 默认 `bottom`，也支持 `top`、`left`、`right`。拖动手柄可停靠到任一边，所有窗口共用。
- `⇧⌘S` 导出可编辑副本。固定批注副本把可见批注写入页面，适用于默认隐藏批注的阅读器。含表单的文档在固定或重新组装页面前提示，保留原件以便继续填写。

**批注**
- `A`:有选区 → 立即高亮;无选区 → 进入高亮模式
- `U`:有选区 → 立即加下划线;无选区 → 进入下划线模式
- `S`:有选区 → 立即加删除线;无选区 → 进入删除线模式
- `M`:有选区 → 创建高亮并进入评论编辑;无选区且命中高亮 → 编辑已有评论
- `T`:翻译选中文字,小窗自动识别中英文并互译，可反转方向、朗读和将译文写入新高亮评论;macOS 15+ 可用
- 「设置 → 通用 → 批注」提供六色预览、系统取色器、十六进制输入和单个或全部还原。`annotations.highlight_color` 默认为 `1`（范围 1–6）。`annotations.highlight_colors` 需要六个值，默认为 `["pink", "yellow", "green", "blue", "purple", "orange"]`，每项可换为 `"#RRGGBB"`。
- `highlight_color_pink` 到 `highlight_color_orange` 根据位置选择第 1 到第 6 个常用色。保留已有自定义按键，第二、第三个位置默认用 `⇧⌘Y` 和 `⌃⌘G`，其余默认为 `none`。旧版 `Cmd+Shift+P` 绑定仍会解除。
- 单击已有标记才显示浮条。按 `1` 至 `6` 或点色球修改整组颜色，浮条同时提供复制摘录、批注和删除。`Esc`、点击外部或切换焦点可收起。拖动从标记处开始选字，单击链接优先打开，右键可换色。只读文件保留评论预览。
- 连续标记只显示模式、色点和 `Esc`。`1` 至 `6` 切换下一笔，文本输入框优先接收数字。撤销改色恢复原标记，保留上次选色。
- `Esc`:退出批注模式 / 关闭 Find bar / 退出全览;演示时先将笔或激光切回指针,再按退出演示
- `D`:删除鼠标所在批注(多行整组删除)
- `Cmd+S`:写回源 PDF
- `Cmd+P`:通过系统打印面板打印焦点阅读区的 PDF，包含未保存批注，保留 PDF 原色；空白、锁定或禁止打印时禁用。快捷键配置为 `print_document`。
- `Cmd+K` → `Cmd+E`:系统 Share 当前 PDF,可选 Original / Flattened Copy / Clean Copy / Highlights
- `File > Export Clean Copy…`:导出移除可见用户批注、保留链接与表单控件的 PDF 副本
- `File > Export Highlights…` / `Export All Open Highlights…`:导出当前 PDF 或当前窗口全部已打开 PDF 的批注;汇总格式按 Document → Page 分组
- `Cmd+Z`:撤销最近一次 PDF 编辑，`⇧⌘Z` 重做，上限 50 步，同一 PDF 的各阅读区共享

**阅读**
- `Cmd+Shift+P` 打开两列命令网格。用方向键选择，按 Enter 或点击执行，按 Esc 或再次按 `Cmd+Shift+P` 关闭。面板打开时可直接按内置组合的第二段。
- `Cmd+0` / `Cmd+9`:适应宽度 / 适应高度
- `Cmd+Option+0`:主阅读区按当前页或当前双页的文字字形边界持续适配,左右各留 12pt,保持垂直阅读位置;保存 `fitTextWidth` 模式,阅读区尺寸或当前页变化后重算,无文本页保留该文档已保存的比例;`fit_text_width` 可在 Settings → Shortcuts 修改,`Cmd+0` 继续适应页面宽度
- `Cmd+=` / `Cmd+-`:放大 / 缩小(进入 manual 缩放)
- 触控板捏合与缩放快捷键保持阅读区中心,保留 PDFKit 原生倍率变化;滑动平移后,后续捏合保持新的中心位置。目录只指定目标页时,按该页顶部定位。
- 菜单、设置和命令面板按实际绑定标注右 Command。物理右 `Cmd+1` / `Cmd+2` / `Cmd+3` / `Cmd+4` 保持 `Single Page` / `Single Page Continuous` / `Two-Up` / `Two-Up Continuous`;`Book` / `Book · Continuous Turn` 默认无快捷键,可从 View 菜单或 Settings 选择
- `C` 在当前单页、双页或书籍布局内切换对应连续状态
- 手动缩放后切换显示模式,按新单页 / 双页布局适应宽度并保留实时阅读锚点
- 书籍模式以居中封面开场,之后显示稳定页面尺寸的左右双页;Fit Width 按实际 spread 尺寸保留水平 32pt / 垂直 24pt 安全边距并完整居中,手动缩小到完整可见时继续居中;普通状态每个横向手势翻一组,Continuous Turn 可在持续手势中逐组翻页;放大时先在 spread 内惯性平移,到边缘后翻页,翻页后的惯性不会连跳;`H` / `←` 与 `L` / `→` 分别翻到上一 / 下一 spread
- `singlePage` 完整放下当前页时双轴居中并钳制空白区域滑动;放大到超出视口后仍允许页内平移
- `L`:切换当前 PDF 的水平平移锁定(保持当前 X 位置并禁止左右滑动与缩放手势；缩放命令及页面 / 文本适配仍可使用，完成后锁定新的 X 位置；竖直滚动与翻页不受影响;按焦点 pane 操作,各文档独立保存并跨启动恢复;书籍模式不启用)
- 单页 / 双页非连续模式下,触控板上下滑动先在页内滚动,到边缘后通过与 `J` / `K` 相同的路径翻页;每次手势最多翻一页 / 一组双页,翻页后消耗剩余手势与惯性,惯性本身不触发翻页。
- 竖直模式 `J` / `↓` 与 `K` / `↑`:直接下一页 / 上一页或一组双页;Book 使用 `H` / `←` 与 `L` / `→`;放大状态同样直接翻页,文本输入上下文让路
- `Ctrl+D` / `Ctrl+U`:下滚 / 上滚半页;非连续模式先走完当前 PDF,到边界才切换连续阅读组中的相邻 PDF
- `G` / `g`:跳到真实文末页底 / 文首页顶
- `Cmd+Option+G`:跳转到页 N(越界给轻量提示)
- `Cmd+[` / `Cmd+]`:按 pane 保存 `sessionID + ReadingPosition` 的精确历史;支持同页不同坐标与跨 PDF 跳转,普通滚动和顺序翻页不入栈
- PDF 内链单击打开可调整大小 / 固定的预览;初始只复制目标页,连续滚动按需加载邻页,最多保留 3 页副本;按文字几何适配目标栏或整页文字宽度,左右各留 12pt,无文本页适配页面宽度;保留预览内链接和独立后退 / 前进的页码、位置、缩放,不修改源 PDF 与批注
- 阅读区 `Option+Click` 内链直接向右新增分屏,`Command+Click` 当前阅读区跳转;预览按钮或 `B` / `Shift+B` 将预览当前位置向右 / 向下分屏,Jump 按钮跳转来源阅读区
- 整页文献链接缺少坐标时，从方括号引用编号定位目标页中唯一、编号边缘对齐的条目；正文与预览内链接共用 `ReferenceLinkDestination`。导航和分屏将未指定坐标解析为目标页边缘；栏检测汇总多行确定栏间空白，末页可按局部单栏正文适配。历史修复差异、识别范围及复测命令见 [引用问题回归记录](docs/reference-link-regressions.md)。
- `O`:侧栏 Outline 可见时聚焦其搜索框,否则展开浮动目录并聚焦;输入筛选、方向键选择、Enter 跳转、Esc 取消,结束后焦点回正文
- 各 pane 右下角显示实际页序 / 总页数,双页显示范围;点击就地输入物理页号,Enter 跳转、Esc 取消
- `Cmd+F` / `Cmd+G` / `Cmd+Shift+G`:Find bar(有 PDF 选中文本时立即带入搜索)/ 下一 / 上一 匹配
- Find bar 内 `Aa` / `Word`:切换区分大小写 / 全词匹配;`↑` / `↓` / `Enter` 选择上一 / 下一结果 / 首次提交搜索;同一 query + scope + options 连续 `Enter` 继续跳转
- `F`:开启 / 关闭鼠标跟随阅读聚焦;遮罩按真实 PDF 页宽定位且不阻断选择、链接、拖拽与滚动
- `Option+F`:调整当前窗口聚焦宽度(Page / Column / Custom)与高度;默认值在 Settings → Reading 或 `[reader]` 配置
- `I`:仅在本次运行中临时切换 light / dark mode,不改配置;再次按下或在 Settings 明确修改 Mode 后恢复持久化设置,并保留各自已选 theme
- `Cmd+K` → `T` 或 `Cmd+T` 打开主题选择器。当前明暗组在前，支持模糊搜索。悬停只高亮，方向键实时预览纸面、窗口、文字和控件。按 Enter 或点击确认，按 Esc 或点击外部恢复。确认时仅更新所选组的预设，保留自定义背景。跨组时，固定外观切换到所选明暗模式，跟随系统则仅临时切换明暗。
- `Cmd+K` → `Cmd+O`:从配置的 PDF 库文件夹扫描并打开二级库浏览面板
- `Cmd+K` → `Cmd+R`:刷新并重扫 PDF 库索引
- `Cmd+K` → `Cmd+L` / `Cmd+K` → `Cmd+S`:打开 Settings 的 Library / Shortcuts 页

**文档与 tab**
- `Cmd+T`:新建空白 tab;空白 tab 不绑定 PDF、不进入最近 / 重开历史、不跨启动恢复
- `Cmd+O`:打开 PDF 或文件夹(自动扫描并打开文件夹内 PDF,支持多选文件夹)
- `Cmd+R`:在 Finder 中显示当前 PDF
- `Cmd+Shift+C`:复制当前 PDF 路径到剪贴板
- `Cmd+Option+Shift+C`（`copy_as_latex`）将选区复制为 LaTeX，也可直接右键点击公式。
- `Cmd+Option+C`:复制当前页为图片(2× mediaBox,含批注,不含夜间滤镜);页面空白处右键同样提供
- 图片上右键“复制图片”：定位嵌入图片并复制该区域的可见内容，支持嵌套对象、内联图片、旋转、裁剪和透明蒙版；优先按图片像素密度或页面 2× 比例渲染，长边上限 8192 像素、总像素上限 1600 万。纯矢量图使用框选复制。
- 阅读区右键“框选复制…”：十字光标拖出矩形，松开后自动复制，`Esc` 或右键取消；反向拖动可用，范围限制在起始页与可见阅读区内。输出为原色白底图片，包含批注，默认页面 2× 比例，沿用相同像素上限；切换文档、调整阅读区尺寸或窗口失去焦点时取消，完成后焦点回阅读器，不新增批注。
- 右键菜单由 Serein 管理，保留原生菜单样式，关闭 PDFKit 默认项及系统自动追加的 Services / Writing Tools。选中文字后直接显示复制、翻译、高亮、下划线、删除线与评论；批注显示摘录、评论、颜色与删除；图片显示图片复制；网页链接保留“在浏览器中打开”和“复制链接”，内部链接沿用阅读导航与历史。复制操作按 PDF 权限显示，Codex 默认位于末尾并遵循集成开关；菜单绑定源文档和点击对象，失效菜单不能在另一文档上修改批注、翻译、框选或发送到 Codex。`Control` 点按与右键共用菜单，保留 `Shift` 选择起点。
- `Ctrl+Cmd+C`:有选区时发送文字到 Codex,否则发送当前页图片;`Ctrl+Cmd+Shift+C`:发送当前 PDF;Reader 右键按当前上下文只显示一项;Settings > General 可关闭 Codex 集成
- `File > Open With` 或 PDF tab 右键:动态选择兼容的已安装应用打开 PDF;`Reveal in Finder` 独立保留
- `Cmd+W`:多屏时只关闭焦点 pane,其余区域补位;单屏时关闭多选 tabs 或当前 tab
- `Cmd+Shift+W`:关闭当前窗口
- `Cmd+Shift+T`:重开上次关闭(栈上限 10)
- `Cmd+Shift+N`:新建窗口
- `Cmd+K` → `Cmd+M`:合并所有窗口到当前窗口
- `Cmd+K` → `Cmd+N`:把当前 PDF 移到新窗口
- `Window > Move Current PDF to Window`:移到指定已有窗口;垂直 / 标题栏 tab 也可直接跨窗拖拽
- `Cmd+Shift+Space`:最近文件启动器;普通打开支持多选,分屏要求单选;阅读器抢回焦点后 `Esc` 仍先关闭面板,点击面板外部同样关闭
- 最近文件 / 打开标签列表中,`Option+Enter` 向右新增分屏,`Option+Shift+Enter` 向下新增分屏;通过 `palette_split_right` / `palette_split_down` 自定义
- `Ctrl+Tab` 以无边框圆角悬浮窗在当前窗口按最近使用顺序切换 PDF，随主题与 Liquid Glass 实时切换。单行紧凑列表显示当前文档标记、未保存圆点、同名目录区分、分屏窗格编号与等宽页码。按住 Ctrl 连按 Tab / Shift+Tab 或方向键循环，松开 Ctrl 确认，Esc 取消，快切模式隐藏底部栏；从菜单或非 Control 快捷键打开时驻留并显示分屏与打开提示。分屏时聚焦已显示的文档或替换焦点窗格。
- 多 PDF 连续阅读:批量打开会预选本批 PDF，也可 `Cmd` / `Shift` 点击多选。tab 右键菜单仅在选中至少两个真实 PDF 时显示“开始连续阅读”，空白 tab 不计入；右键未选中的 tab 后按新选择重新判断。仅连续组内 tab 显示“退出连续阅读”。
- 两种标签的右键菜单都可将指定 PDF 移至其他打开窗口或新窗口，保留阅读位置并前置目标窗口。空白标签不显示移动入口。
- `Cmd+Shift+[` / `Cmd+Shift+]`:上一 / 下一 tab
- 连续模式切换 PDF 时保存并恢复阅读区顶部的页内位置，包括顶部仍显示上一页、当前页已进入下一页的跨页状态。
- 物理左 `Cmd+1` / `Cmd+2` / `Cmd+3`:激活当前窗口第 1 / 2 / 3 个 tab
- `Option+Click` tab:在当前 pane 右侧新增目标 PDF 阅读区,保留已有对照内容;两种 tab 悬停均显示含扩展名的完整文件名

**布局**
- `Cmd+B` 仅切换垂直标签的显隐。`Cmd+Option+B` 独立切换导航栏。两者均保持标签方向和阅读锚点。
- `Cmd+Shift+1` / `Cmd+Shift+2`:垂直 sidebar tabs / 水平 titlebar tabs
- `Cmd+Shift+L`:导航栏 Outline / Pages 切换
- `B` / `Shift+B`:向右 / 向下预览新窗格，可搜索当前窗口已打开的 PDF 和最近文件，方向键选择，Enter 确认，或直接单击文档行或 PDF 标签。默认选择当前 PDF，保留页内位置。确认后才保存分屏，Esc 或 Cmd+W 取消选择。空间不足时停止新增。
- `Ctrl+H/J/K/L`:按左 / 下 / 上 / 右移动 pane 焦点,编辑文本时保留原生输入快捷键
- 分屏时也可用 `Option+方向键` 移动焦点，`Cmd+方向键` 交换相邻窗格。拖动右下角状态栏到另一窗格中央可交换位置，拖到边缘可重新分屏。右键状态栏可放大、均分布局、关闭窗格或退出分屏。放大后点击右下角图标恢复。
- `Cmd+Shift+Return`:焦点 pane 临时占满主阅读空间,再次按恢复布局、位置与比例
- `Cmd+Ctrl+\`: 仅在已分屏时启用（`Exit Split` / `退出分屏`），将当前分屏组折叠为焦点文档单屏；从文档栏或顶栏将 PDF 标签拖到任意阅读区左 / 右 / 上 / 下边缘可四向分屏，拖到中心替换该窗格，跨窗拖拽直接移入并分屏；View 菜单提供向右 / 向下新增分屏与退出分屏。
- `Cmd+Shift+O` 进入或退出全览。方向键或 `H/J/K/L` 移动选择，直接输入页码定位，按住空格放大预览。单击或按回车跳转，`Esc` 返回原阅读位置。捏合或用缩放快捷键调整缩略图大小。
- `Cmd+L`:进入 / 退出演示模式(直接全屏播放,页面完整适配并复用单页居中钳制,退出后恢复进入前布局)
- 演示中 `P` / `R`:切换临时笔 / 激光,重复按键回到指针;`V`:回到指针;`Cmd+Z`:撤销当前页最后一笔;`E`:清空当前页墨迹;`Esc`:先回到指针,再按退出演示
- 演示工具栏为底部居中的单排图标，尺寸 192 × 34 pt，按工具、墨迹操作和固定按钮分组，悬停提示包含快捷键。默认固定，取消固定后自动隐藏，移到阅读区底部中央或点击展开按钮即可显示。激光移动轨迹自动淡出。
- `Cmd+Ctrl+L` 切换沉浸阅读，隐藏侧栏和标签。单独打开目录时保留隐藏的标签。演示模式单独保存并恢复界面状态。

**系统**
- `Cmd+H` / `Cmd+Option+H`:隐藏当前 app / 隐藏其他 app
- `Cmd+M`:最小化当前窗口
- macOS 绿灯菜单:主窗口支持系统 Full Screen、Move & Resize、Fill、Center、Fill & Arrange;默认打开尺寸保持宽裕,最小尺寸保持可进入系统半屏与四分屏布局

### 4.4 PDF 保存策略

- 关闭分屏、切换文档、保存、分享或交给其他应用前，先将文字草稿提交到源文档。
- 页面变更需手动保存。撤销或重做回最近保存的页面版本后，批注恢复原定时保存策略。

- 高亮 / 下划线 / 删除线新增或删除后只更新 session 与 dirty 标记,**不立即落盘**
- 多行批注视为一组,删除任一行时整组删除
- `Cmd+S`:当前文档未保存批注覆盖写回源 PDF
- 关闭 dirty tab 或退出 app 时必须提示 `Save / Cancel / Discard`
- 自动保存:默认 `10 min`,至少支持 `10 min` / `never`;失败需显式提示

## 5. 数据模型

### 5.1 `DocumentSession`

| 字段 | 说明 |
|---|---|
| `id: UUID` | session 唯一标识 |
| `url: URL` | PDF 位置 |
| `title: String` | 标题或文件名 |
| `pageCount: Int?` | 激活或搜索后得到的页数元数据 |
| live `PDFDocument` | 不存入 session,由 `DocumentStore` 按需加载并通过小容量 LRU 保留当前 / 分屏 / 最近文档 |
| `currentPageIndex: Int` | 当前页 |
| `displayMode` | 六种阅读模式：单页 / 单页连续 / 双页 / 双页连续 / 书籍 / 书籍连续翻页 |
| `scaleMode` | `fitWidth` / `fitHeight` / `fitTextWidth` / `manual` |
| `zoomScale: CGFloat` | 缩放比例 |
| `isHorizontalPanLocked: Bool` | 当前文档的水平平移锁定,随阅读状态保存 |
| `lastReadPosition` | 页码 + 页内位置 |
| `needsInitialReadingPosition` | 无持久化阅读位时,首次布局落到真实页顶而非 PDF 坐标原点 |
| `outlineTree: [OutlineNode]` | 目录树 |
| `isDirty: Bool` | 是否有未保存的批注或页面改动 |
| `fileSnapshot` | 外部文件变化检测快照(mtime / size / inode) |
| `annotationSavePolicy` | `after10Minutes` / `never` |
| `undoStack` | 批注与页面操作共用的撤销栈，上限 50 |
| `searchCache` | 内部搜索构建缓存(query + options + snippet + page + selection),不作为 UI 读取接口 |

### 5.2 `DocumentStore`

- 管理 sessions(open / close / activate / reorder / 跨窗口 move)
- 维护多个 `WindowWorkspace`,驱动多窗口 / 分屏 / 焦点 pane / 导航栏模式 / 搜索 scope
- 每个 `WindowWorkspace` 直接保存该窗口的标签、搜索和分屏组。同文件跨窗共享批注与撤销记录。
- 维护公开 tab 与内部阅读 session 的关系,按 `ReaderLayoutGroup` 恢复分屏布局和焦点
- 按需创建 `PDFDocument`,用小容量 LRU 保留当前 pane / 分屏 pane / 最近文档;干净后台文档可释放
- 窗口关闭后释放不再被引用的会话和缓存，其他窗口仍在使用的共享 PDF 和批注历史继续保留。
- 监听已打开 PDF 的外部改写;clean session 清理缓存并触发 UI 重读,Reader 在替换 document 前捕获实时阅读位并恢复;dirty session 不自动刷新
- 窗口会话以版本 3 写入 `Serein.WindowState`，只恢复退出时打开的窗口。旧版 Space 会话不迁移。最近文档和单个 PDF 的阅读进度独立保存。每个窗口保留最多 10 个最近关闭的标签。
- `DocumentStoreChange` 区分 chrome / content / `readingPosition`;翻页与缩放写回不触发 tab / search / annotations 列表全量重建;窗口快照含各 session 阅读状态,磁盘写入串行去重并 debounce
- Reader 在缩放命令与新增高亮通知前完成待写回阅读状态,避免刷新时恢复旧位置或旧缩放
- `searchSnapshot(in:)` 纯读；query / scope / options、pane 焦点、tab 与热重载边界显式调用 `rebuildSearchIfNeeded(in:)`
- `ReadingStateStore` 每文档阅读位:上限 500(LRU)、磁盘写入 debounce、退出时 flush;失败走 `os.Logger`
- 提供 tab 模式切换

### 5.3 `WindowWorkspace`

| 字段 | 说明 |
|---|---|
| `id: UUID` | window 唯一标识 |
| `groups` / `activeGroupID` | 当前窗口的分屏组与活动组 |
| `documentMRU` | 当前窗口的文档最近使用顺序 |
| `sessionIDs` / `selectedSessionIDs` | 当前窗口公开 tab 顺序与多选集合的计算入口 |
| `continuousReadingState` | 当前窗口的有序多 PDF 连续阅读组 |
| `tabPresentationMode` | 当前窗口 tabs 形态 |
| `rightSidebarMode` | `outline` / `pages` / `search` / `annotations` |
| `searchQuery` / `searchScope` | 当前窗口搜索上下文 |
| `readerLayout` / `focusedPane` | 当前分屏组的布局树与焦点计算入口 |
| `isSplitEnabled` | 当前布局是否包含多个 pane |
| `recentlyClosedURLs` | 当前窗口最近关闭 tab 栈 |
| `leftSidebarWidth` / `rightSidebarWidth` | 分别为文档栏和导航栏宽度，随功能换边。上下排列共用导航栏宽度。 |
| `navigatorPosition` / `stacksSidebars` / `stackedTabsFraction` | 导航栏默认在右，默认分居两侧。上下排列时文档栏初始占 35%，可拖动分隔条调整，双击均分。 |
| `windowFrame` | 窗口位置与尺寸(`WindowFrame`),移动/缩放及关闭退出时持久化,启动按可用屏幕边界校验恢复,全屏与演示模式不覆盖;新窗口沿来源窗口级联 |

文档栏默认宽度为 220 pt，默认最小宽度为 180 pt。`layout.left_sidebar_min_width` 同时约束启动恢复与拖动；恢复的窗口宽度过小时，显示宽度按下限调整。

### 5.4 辅助模型

| 模型 | 用途 |
|---|---|
| `ReaderState` | 阅读区 UI 状态 |
| `OutlineNode` | 目录树节点 |
| `ReadingPosition` | 页码 + 页内定位 |
| `TabPresentationMode` | `verticalSidebar` / `horizontalTitlebar` |
| `ReaderLayoutGroup` | 布局树、pane → session 映射、焦点与临时放大 pane |
| `ReaderLayoutNode` / `ReaderPane` | 递归方向 / 比例节点与稳定叶子 ID |
| `OutlineLocationResolver` | 侧栏与浮动目录共用的页内章节定位 |
| `AnnotationSavePolicy` | `after10Minutes` / `never` |
| `HighlightPalette` | 按主题解析色值，`HighlightPreferences` 保存六个常用色和选择位置 |
| `DocumentEdit` | 批注与页面编辑历史 |
| `SearchSnapshot` | 当前窗口不可变搜索结果与构建 source |
| `ThemeRegistry` / `ThemeSnapshot` | curated 主题 descriptor 注册表与不可变颜色快照 |

## 6. 项目结构

```text
App/                                      # AppKit 入口、窗口与设置/启动器
  AppMain.swift                           # @main 入口,构造 NSApplication 与 AppDelegate 并 run
  AppDelegate.swift                       # 应用委托:窗口生命周期、配置加载、自动保存与动作路由
  AppDelegate+Menus.swift                 # 主菜单构建、快捷键同步与菜单项校验
  AppDelegate+ContextCommands.swift       # 按焦点和点击位置分发工具、阅读区与批注命令
  AppDelegate+Palettes.swift              # 命令面板、最近文件、PDF 库与标签切换面板编排
  AppDelegate+ExportAndShare.swift        # 打印、分享、纯净副本、高亮导出、Codex 与外部打开
  AppUpdateCoordinator.swift              # GitHub 更新:启动检查、菜单、下载进度、安装重启
  AppUpdateWindowController.swift        # 版本亮点、下载和重启操作
  MainWindowController.swift              # 主窗口控制器:工具栏、titlebar tabs 宿主、demo/immersive 模式
  MainWindowController+ContextCommands.swift # 标签、侧栏、窗格命令的可用性与执行
  ReaderShortcutWindow.swift              # 自定义 NSWindow,拦截 keyDown 分发 reader 快捷键
  SidebarHostController.swift             # 按窗口偏好装载侧栏与上下分区
  SplitViewController.swift               # 三栏 NSSplitViewController:左 tabs / 中 reader / 右 sidebar
  SettingsWindowController.swift          # 设置窗口、配置同步和当前阅读窗口绑定
  SettingsHighlightColors.swift           # 常用色、预览、色值输入与还原
  SettingsWorkspaceView.swift             # 分类导航与设置内容区
  SettingsForm.swift                      # 表单分组、行与列表操作按钮
  SettingsReaderIllustration.swift        # 外观和布局共用的阅读窗口示意图
  SettingsLibraryView.swift               # PDF 库文件夹列表与空态
  SettingsToolsView.swift                 # 工具栏与右键菜单的排序、显隐和快捷键录制
  SettingsShortcutRow.swift               # 快捷键录制、默认值与内置组合键
  ThemePaletteController.swift            # 明暗主题分组、筛选、色样和预览确认
  CommandPaletteController.swift          # 紧凑网格命令面板与键盘交互
  CommandPaletteState.swift               # 命令网格导航与高亮选择状态(纯模型)
  ShortcutSequenceView.swift              # 单段 / 二段快捷键的符号芯片视图
  RecentFilesPaletteController.swift      # 最近文件启动器的窗口与交互控制器
  RecentFilesPaletteState.swift           # 最近文件启动器的查询匹配与多选状态(纯模型)
  PDFLibraryPaletteController.swift       # PDF Library 二级浏览面板:库 tab / 文件夹 / PDF 列表 / 搜索
  OpenTabsPaletteController.swift         # 当前窗口文档切换与 Ctrl 松键确认
  OpenTabsPaletteState.swift              # MRU 列表冻结顺序与选中状态(纯模型)
  SereinOpenURLResolver.swift             # `serein://open?file=` URL 解析与本地 PDF 校验

Core/                                     # 文档 / 窗口 / 配置 / 持久化 核心模型
  AppConfiguration.swift                  # config.toml schema、默认值与 AppConfigurationStore 读写
  AppUpdateService.swift                  # GitHub Releases 检测 / 下载 DMG / 安装替换
  ReleaseNotes.swift                      # 从发布说明提取双语亮点与升级提醒
  Localization.swift                      # L10n 中英双语文案解析
  SecurityScopedAccessController.swift    # `/Users` 等访问 root 的 security-scoped bookmark 持久访问
  PDFLibrary.swift                        # PDF 库扫描、root / folder / item catalog
  CleanPDFService.swift                   # 生成保留 Link / Widget、移除可见用户批注的 PDF 副本
  PDFPageImageService.swift               # 当前页与框选区域栅格化、原生剪贴板写入
  PDFEmbeddedImageService.swift           # 按页解析嵌入图片、变换与裁剪，按需生成复制图像
  DocumentStore.swift                     # 多文档 + 多窗口中枢:状态、缓存、搜索、缩放与阅读位
  DocumentStore+WindowsAndTabs.swift      # 多窗口增删合并、标签管理、连续阅读与嵌套分屏
  DocumentStore+Annotations.swift         # 批注缓存、撤销/重做、dirty 跟踪与自动保存任务
  DocumentStore+PDFEditing.swift          # 页面编辑、批注变更与多阅读区坐标同步
  DocumentEdit.swift                      # 同一文档的撤销与重做操作
  CommandLayout.swift                     # 各场景命令列表、排序与显隐的默认值和持久化
  PDFToolbarOptions.swift                 # 全局工具栏显示方式和停靠位置
  PDFDocument+Permissions.swift           # 批注、组装、复制和固定副本权限
  DocumentStore+Persistence.swift         # 状态恢复、延迟合并快照落盘与错误定义
  DocumentStorePersistence.swift          # UserDefaults 编解码窗口、阅读状态与完整分屏布局
  DocumentSession.swift                   # 单文档会话:页码、缩放、显示模式、dirty、undo 栈等
  PDFFileMonitor.swift                    # 已打开 PDF 的外部改写监听与文件快照
  DocumentAnnotations.swift               # 高亮分组 / 缓存 / 导出 相关数据模型
  DocumentSearch.swift                    # PDF 全文匹配与 preview snippet 构造(DocumentSearchService)
  OpenDocumentSelectionResolver.swift     # 多文档批量打开时的落位与选中决策
  WindowWorkspace.swift                   # 窗口标签、布局组、搜索、侧栏状态与文档 MRU
  ReaderLayout.swift                      # 分屏组、递归布局树与稳定 pane ID
  OutlineLocationResolver.swift          # 根据阅读区顶部页内坐标定位当前章节
  OutlineExtractor.swift                  # PDFDocument.outlineRoot → [OutlineNode] 转换
  OutlineNode.swift                       # Outline 树节点数据结构
  OverviewGridLayout.swift                # 全览网格的页序排布几何
  ReaderState.swift                       # 当前阅读区的夜间状态和连续标记模式
  ReaderDisplayMode.swift                 # 显示模式 / 缩放模式 / ShortcutCommand 枚举
  ReadingPosition.swift                   # 页码 + 页内坐标的阅读位置
  ReadingStateStore.swift                 # 每 PDF 的阅读状态 UserDefaults 持久化
  RecentFilesStore.swift                  # 最近文件 URL 栈 UserDefaults 持久化
  PDFTextSanitizer.swift                  # PDF 文本清洗(去控制字符、折叠空白)

UI/LeftTabs/                              # 垂直标签与临时预览
  VerticalTabsViewController.swift        # 文档标签与拖放
  FloatingTabsView.swift                  # 悬停开关时复用已收起的文档列表

UI/TitlebarTabs/                          # 标题栏水平 tabs
  TabOverflowPickerController.swift       # 溢出标签的查找与切换
  TitlebarTabsController.swift            # 标题栏 tabs 控制器,挂在 NSToolbarItem 上

UI/CenterReader/                          # 中栏阅读区
  ReaderWorkspaceViewController.swift     # 动态 Reader 生命周期、嵌套分屏、焦点与放大还原
  ReaderSplitHostView.swift               # 局部分隔比例、最小尺寸与方向邻区几何
  ReaderPageCounterView.swift             # 各区实际页序 / 双页范围与就地输入跳页
  FloatingOutlineViewController.swift     # 导航栏隐藏时的 Notion 式目录 rail + hover / 高度拖拽 overlay
  ReaderViewController.swift              # 单 Reader 生命周期、刷新、查找条与批注入口
  ReaderPDFView.swift                     # ReaderPDFView、PDFReaderClipView、空态字标与拖放视图
  BlankPageView.swift                     # 空白页文件入口、最近列表与悬停路径
  ReaderViewController+NavigationAndHistory.swift # 翻页、跳转、跨会话导航历史与内链路由
  ReaderViewController+ScaleAndViewport.swift # 缩放适配、侧栏过渡预览、视口锚点与私图几何
  ReaderViewController+OverviewAndInput.swift # 全览网格、触控板翻页/缩放改写与水平锁定
  OverviewGridView.swift                  # 全览页网格视图
  OverviewPageItemView.swift              # 缩略图、页码和选中状态
  ReaderReferencePreviewController.swift  # 可固定 / 调整大小的连续内链预览、独立历史与当前位置分屏
  ReferenceLinkDestination.swift          # 内链目标解析与跳转结果
  ReferencePreviewColumnLayout.swift      # 内链预览的双栏文本布局
  ReferencePreviewPageWindow.swift        # 初始一页、最多三页的邻页副本窗口
  ReaderAnnotationInteractionController.swift # 高亮 hit-test、hover 预览、菜单、评论面板与 pulse
  HighlightToolsView.swift                # 已有文字标记的浮动色板及常用操作
  AnnotationCommentEditorViewController.swift # 批注旁评论编辑卡片的宿主与键盘处理
  AnnotationCommentPlacement.swift        # 评论图标命中旁的空白落位计算
  AnnotationPreviewView.swift             # 高亮 hover 评论预览卡片
  PresentationAnnotationOverlayView.swift # 演示模式下随页同步的批注覆盖层
  PDFContainerView.swift                  # PDFView 宿主,承载阅读聚焦 overlay,切夜间模式时同步背景色
  ReaderAreaSelectionView.swift           # 单次框选复制、页内裁剪、取消与主题刷新
  ReadingFocusOverlayView.swift           # 鼠标跟随圆角镂空遮罩、页 / 栏 / 自定义宽度几何
  ReadingFocusControlsViewController.swift # 当前窗口聚焦宽高紧凑调节面板
  ReaderShortcutsController.swift         # reader 快捷键(j/k/g/…)分发
  FindBarView.swift                       # find bar:查询框 + scope / 大小写 / 全词切换 + 匹配导航按钮

UI/RightOutline/                          # 导航栏 outline / pages / search / annotations
  RightSidebarViewController.swift        # 导航栏容器,segmented 切换四种子模式
  OutlineViewController.swift             # 可筛选目录树与折叠状态
  SearchResultsViewController.swift       # 搜索命中列表,支持跨 session 跳转
  AnnotationsViewController.swift         # 批注列表与 comment 编辑

UI/Shared/                                # 跨栏复用视图
  CommandMenu.swift                       # 右键菜单命令绑定、快捷键提示与分隔线整理
  PDFToolStrip.swift                      # 工具按钮、停靠位置与窄窗溢出菜单
  HighlightSwatches.swift                 # 设置和浮条共用的色球及菜单
  PDFThumbnailRequest.swift               # 全览、导航栏和合并窗口可取消的缩略图请求
  DocumentTabItemView.swift               # sidebar / titlebar 两种样式的单个 tab 条目视图
  CompactPalette.swift                    # 紧凑启动器共用的 panel、行视图与键盘转发 table
  SidebarMaterialView.swift               # 侧栏主题表面
  WorkspacePanelView.swift                # 阅读区和设置共用的面板与玻璃选中背景
  TabWindowMoveMenu.swift                 # 标签右键菜单的跨窗口移动操作
  TabListSupport.swift                    # 文档栏与标题栏标签共用的列表协调与拖放校验
  TabDragPayload.swift                    # tab 拖拽载荷与拖源按钮
  TabsFingerprint.swift                   # tab 列表重建的差异指纹
  ThemedSearchFieldCell.swift             # 主题适配的搜索框 cell
  ThemedTableRowView.swift                # 主题适配的表行选中样式

Features/Translation/                     # 选区翻译与译文注释
  ReaderTranslationController.swift       # AppKit 翻译小窗与语言选择
  AppleTranslationBridge.swift            # macOS 15+ SwiftUI TranslationSession 桥接
  SelectionTranslation.swift              # 原选区绑定、异步请求校验与单次批注写入
  EnglishDictionary.swift                 # 内置英英词典查词
  TranslationPanelContent.swift           # 翻译小窗展示内容的模型

Features/PDFTools/                        # 页内编辑、签名、表单、整理、合并和固定副本
EPUB/                                     # ZIP 按需读取、包与目录解析、正文、样式和有界排版片段
UI/EPUB/                                  # EPUB 阅读视图、文字排版与图片附件

Features/Annotations/                     # 高亮批注功能域
  HighlightColor.swift                    # 六种预设、自定义 sRGB 与全局常用色
  PDFMarkupReader.swift                   # 导入时识别文字标记，保留已有高亮的透明度
  HighlightService.swift                  # 应用 / 删除 / 重建 高亮的核心逻辑
  HighlightExporter.swift                 # 单文档 / 当前窗口汇总导出 Markdown / Plain / JSON
  CommentIconPlacement.swift              # 评论小圆点相对高亮的落位策略

Features/Codex/                           # Codex 集成
  CodexShareCoordinator.swift             # codex:// 预填与临时页图导出

Features/ExternalApps/                    # 外部应用集成
  ExternalApplicationService.swift        # 已安装 PDF 应用探测与 Open With 打开

Features/Theme/                           # 主题与夜间模式
  ThemeRegistry.swift                     # 主题 descriptor、背景覆盖与不可变 snapshot
  ThemePresets.swift                      # Rosewash 主题色表与 PDF / chrome 推导
  ThemeBackground.swift                   # 自定义纸面、窗口背景与文字对比度
  ThemeManager.swift                      # @MainActor 全局主题选择唯一持有者
  NightModeStyle.swift                    # 基于 immutable snapshot 的动态颜色与 PDF 映射 facade

Resources/                                # 资源
  Info.plist                              # Bundle 信息与 PDF、EPUB 文档类型声明
  AppIcon.svg                             # 应用图标矢量源文件
  AppIcon.icns                            # 应用图标(发布)
  AppIcon.png                             # 应用图标(1024×1024 透明导出)

Scripts/                                  # 打包与校验脚本
  test.sh                                 # XCTest + Swift Testing 全量测试入口
  ensure-local-codesign-identity.sh       # 创建 / 复用本机稳定签名身份
  make-app.sh                             # 构建 .app(稳定本机签名)
  make-dmg.sh                             # 打包 .dmg
  make-icon.sh                            # 从 AppIcon.svg 生成 PNG / .icns 与官网图标
  check-website.py                        # 下载页版本与链接一致性检查
  verify-github-update.sh                 # GitHub 更新通道端到端校验

Tests/SereinTests/                      # Swift Testing + XCTest 测试套件
  AppConfigurationTests.swift             # 配置加载 / 写回 / shortcut 冲突
  DocumentStoreTests.swift                # 多文档 / 多窗口 / 分屏 / 搜索 scope 等核心行为
  ReadingStateStoreTests.swift            # 阅读状态持久化
  RecentFilesStoreTests.swift             # 最近文件栈
  OutlineExtractorTests.swift             # PDF outline 解析
  OutlineViewControllerTests.swift        # 目录树视图交互
  FloatingOutlineViewControllerTests.swift # 浮动目录显隐 / hover / 自适应高度 / 拖拽上限 / 跳页 / overlay 布局
  VerticalTabsViewControllerTests.swift   # 文档栏 tabs 行为
  TitlebarTabsControllerTests.swift       # (若存在)标题栏 tabs 行为,否则见 WindowChromeTests
  RightSidebarViewControllerTests.swift   # 导航栏模式切换
  SearchNavigationTests.swift             # 搜索结果导航与跨 session 跳转
  FindBarViewTests.swift                  # find bar 输入 / scope / 导航
  AnnotationsViewControllerTests.swift    # 批注列表 / comment 编辑
  AnnotationSaveTests.swift               # 手动 / 自动批注保存策略
  CleanPDFServiceTests.swift              # Clean Copy 保留 Link / Widget 且不污染源文档
  PDFPageImageServiceTests.swift          # 整页 / 区域栅格化、旋转、批注与剪贴板写入
  PDFEmbeddedImageServiceTests.swift      # 图片定位、嵌套 / 内联对象、裁剪、透明蒙版与复制权限
  ReaderAreaSelectionViewTests.swift      # 拖动、取消、焦点返回与主题切换
  ReaderContextMenuTests.swift            # 单击与拖选、缩放中的标记定位、权限、源选区与链接
  HighlightPaletteTests.swift             # 六色配置、设置与快捷键同步、颜色及透明度往返
  HighlightServiceTests.swift             # 高亮 apply / remove / 分组
  HighlightExporterTests.swift            # 三种导出格式
  HighlightUndoTests.swift                # 撤销栈上限与 added/removed 还原
  NightModeStyleTests.swift               # 夜间反色映射
  ReaderShortcutsControllerTests.swift    # reader 快捷键分发与文本上下文让路
  CommandLayoutTests.swift                # 布局配置往返、设置联动与快捷键分发
  WindowContextCommandTests.swift         # 标签、侧栏与分屏菜单的操作目标
  CommandPaletteStateTests.swift          # 命令网格导航、快捷键序列与高亮状态
  ThemePaletteTests.swift                 # 前缀按键、临时预览、取消与持久化
  CommandPaletteControllerTests.swift     # 命令面板网格、执行与二段式键处理
  RecentFilesPaletteStateTests.swift      # 启动器模型的过滤 / 多选
  RecentFilesPaletteControllerTests.swift # 启动器控制器交互
  OpenTabsPaletteStateTests.swift         # MRU 初选 / 循环 / 冻结顺序
  OpenTabsPaletteControllerTests.swift    # 列表键盘 / 松键确认 / 取消与分屏
  WorkspaceLayoutStateTests.swift         # 窗口、嵌套布局、共享文档与持久化
  WorkspaceWorkflowTests.swift            # 真实 PDF 四区阅读、切换与放大还原
  SelectionTranslationTests.swift         # 翻译结果绑定、取消、重复写入与批注保存
  WindowChromeTests.swift                 # 窗口 chrome / 工具栏 / titlebar tabs 行为
```

### 测试约定

2027-01-02，v0.13.0 发版检查复现三处异步时序问题。

- `24523f8` 让更新助手独立运行。`AppUpdateServiceTests.testScheduleInstallAndRelaunchStagesDMGAndReplacesAppInDetachedSession` 曾在重启标记写入后立即断言临时目录已删除。模拟程序现在等到暂存完成才退出，测试等到助手清理目录后核对替换与重启。让重启命令晚 250 ms 返回可以复现旧问题。
- `fc1e3af` 处理了页面布局完成后圆点被遮挡的问题。这次入口是 `CommentIconOverlayTests.testCommentChangesRefreshDotsWithoutResizingReader`。首次挂载与后续编辑都要等到自绘圆点数量正确、原生图标已隐藏。隔离副本中将评论刷新延后 180 ms，修复前复现失败，修复后整组通过。
- `PresentationAnnotationOverlayViewTests.testPageCoordinateRoundTripSurvivesCropRotationAndZoom` 旋转已挂载的页面后立即关闭窗口。GitHub 上运行到 `ReaderCommentCardTests` 时，主队列才处理 PDFKit 的 `didRotatePageNotification:` 回调，崩溃于 `layoutDocumentView`。沿用 `cd8954a` 里评论命中测试的做法，旋转前解绑文档，重新挂载后检查四个方向和两档缩放的坐标转换。
  - 引用预览测试也触发了同一回调。Mac mini 上连续运行 `ReferencePreviewHistoryTests.testSourceLinkHitTestingSurvivesRotationAndOffsetCropBox` 和 `ReferencePreviewScrollingTests.testDeclinedSplitKeepsPreviewOpen` 即可复现。前者在挂载源文档前裁剪和旋转目标页，`ReferencePreviewTests.testTargetIsVisibleWithRotatedAndOffsetCropBoxes` 直接用独立文档创建预览。三项回归一起通过。

PDF 滚动位置延迟写回期间调整菜单，外观通知会让阅读器重新应用旧坐标。在 870 × 620 的窗口里，`ReaderContextMenuTests.testColorLayoutKeepsOriginalSwatchAndSelectedMarkTarget` 的标记从可见位置移出了视口。阅读器现在先提交待写回的位置，再比较显示状态。`NavigationHistoryTests.testChangingMenuLayoutKeepsThePendingPDFScrollPosition` 同时检查可见位置、保存位置与导航历史。

`1cb0f66` 在布局和窗口更新后对齐原生窗口按钮。切换标签或分屏焦点时，AppKit 在更新标题和文件 URL 的当下会将按钮向左、向上各移 2 pt。现在同步对齐，`SidebarChromeRegressionTests.testWindowControlsStayAlignedAcrossTabAndPaneFocusChanges` 检查两种标签布局下切换当下和再次布局后的三个按钮坐标。`WorkspaceLayoutStateTests.testInterruptedPaneTransitionsKeepLiveReadersAtFinalGeometry` 覆盖连续放大还原、交换、均分以及退出分屏与关闭窗格的阅读位置差异。

搜索回退分别验证导航目标、持久化历史和实际视口。连续阅读到文档末尾时，滚动边界可能让上一页仍位于视口顶部；回退后的视口应与离开前的页码、页内坐标和缩放比较，不能假定视口顶部页等于搜索目标页。

常显滚动条占用阅读宽度时，`dbdcd79` 已让捏合和键盘缩放以 PDFView 中心为基准。文字宽度适配需要以实际可见区域为准，先前却用 PDFView 中心恢复位置，17 pt 滚动条会使正文偏移 8.5 pt。现在按裁剪区中心恢复文字位置，缩放后若滚动条改变可用宽度，再按新宽度计算一次。`ReaderTextWidthTests` 覆盖浮动与占位滚动条，`SidebarChromeRegressionTests` 检查侧栏动画结束后的比例和定位，`ReaderMagnificationTests` 验证手动缩放中心。批注编辑器宽度以滚动视图内容区为准，批注卡的位置误差按视图点计算。

`ff34354` 让纯批注更新不再重放旧阅读位置。常显滚动条下，PDFKit 漏发手动缩放通知时可能没有滚动事件补写倍率。新增高亮先提交待写位置，再单独同步手动倍率。`WindowChromeTests.highlightingKeepsLiveManualScaleWhenStoreMissedScaleChange` 在占位滚动条下移除缩放监听，验证界面和会话倍率一致。

首次在空窗口打开 PDF 时，恢复侧栏只分配布局，保留文档的手动缩放。`6418dc6` 引入的侧栏切换路径曾把初始阅读区宽度从 1480 pt 缩到 939 pt 的过程计入缩放，导致目录跳至第二页时视口顶部仍显示第一页。`SplitViewController.handleDocumentStoreDidChange` 将显式侧栏操作和内容加载分开处理。`WindowChromeTests.outlineSelectionNavigatesToExactPointAndBack` 检查初始缩放、目录目标、实时页码和返回位置。

GitHub 的 macOS 27.0.1 环境触发了两项几何差异。`ReaderPageCounterIntegrationTests.lockSharesBottomCornerAndStaysVisibleWithoutPageNumbers` 按 `NSStackView` 使用的对齐矩形检查锁和页码的中心，误差上限为一个物理像素。`WindowChromeTests.singlePageZoomKeepsViewportCenterStable` 在本机启用占位滚动条时复现了 20.76 pt 的偏差。测试现在用 `NSClipView` 的实际下边界计算页底位置，覆盖两种窗口尺寸与浮动、占位两种滚动条。

窄屏回归（680 × 960 pt）：`8590f75` 修正过小屏幕的侧栏与缩放测试。此次 `documentStoreRefreshKeepsAdjustedRightSidebarWidth` 按窗口宽度定位分隔线，避免把分隔线拖出窗口。`singlePageZoomKeepsViewportCenterStable` 覆盖普通视口和页底受限视口。手动缩放在页底可能没有最后一次滚动通知，`applyManualZoom` 主动记录实际视口，避免沿用缩放前的位置。

文本宽度适配下切换 PDF 时，恢复目标位置前的临时首页视口不能写回阅读状态。`4390745` 已覆盖连续布局中顶部页与当前页不同的情况，`1373849` 已处理标签移至标题栏时的阅读中心；本次入口为 `fitTextWidth` 模式下重新绑定文档，修复 `applyFitTextWidth` 提前覆盖保存位置的问题。`ReaderTabPositionTests.textFitTabSwitchPreservesStoredAndVisibleReadingPosition` 使用完整窗口，覆盖两种标签布局、页间距开关、三次往返切换，同时检查会话与独立阅读状态中的页码，以及后续状态通知后的视口坐标。

本地复现远端 870 pt 宽窗口与常显滚动条后，固定在 x=860 的分隔条会触发最小宽度约束，两个侧栏还会挤占分屏需要的最小宽度。侧栏持久化测试按窗口宽度设置分隔条，分屏与单页缩放测试先收起侧栏，确保能分出两个阅读区、缩小后不会碰到页面边界。页码与锁图标在 1× 屏幕上按半点精度比较中心。保留原有布局与缩放断言。

四区工作流测试收起左右侧栏，覆盖 800 × 600 与 1480 × 940 两种窗口请求尺寸。AppKit 可能按当前屏幕缩小窗口，因此操作前检查实际可用分屏空间，再逐步验证阅读区数量与焦点，最后验证多窗口切换和关闭行为。生产界面继续使用每区至少 320 × 160 pt 的限制。

窄屏回归覆盖两种 tab 形态、795 / 560 pt 窗口宽度，以及空窗、PDF、搜索条开关和空白 tab。隐藏搜索条后，阅读区的适配尺寸应允许原有 320 pt 下限；搜索条显示时仍铺满阅读区。

切换 PDF 的文件名提示是另一种触发：`11ad043` 处理隐藏搜索条的固定最小宽度，这次是可见提示里的长文件名。标签默认抗压缩优先级 750 高于中栏保持优先级 250 和窗口保持尺寸的 500，没有空格的长文件名会把阅读区和窗口撑宽，页面在超出屏幕的阅读区内居中，看起来偏右，Fit Width 也会截掉右侧。提示标签的横向抗压缩优先级现在低于中栏保持优先级，长文件名改为中间截断。入口为打开或切换 PDF 时的提示，回归测试 `WindowChromeTests.longSwitchTitleToastDoesNotWidenNarrowWindow` 在 800 pt 窗口中打开长文件名 PDF，检查窗口宽度不变。

评论双击测试先固定 100% 缩放并显示目标高亮，再通过 AppKit 事件队列派发按下 / 抬起事件，验证评论卡进入编辑状态且右栏保持关闭。此前 `a2844fc` 修复图标命中对 `currentEvent` 的依赖；本次入口为 `AnnotationsViewControllerTests.testDoubleClickHighlightOpensOwnCommentPanel`，补充首次 fit-width 重排使点击坐标失效，以及缺少抬起事件使 PDFKit 等待的触发条件。

标签改名测试等待主队列提交回调后再检查名称与焦点。`51bb52e` 已覆盖切换工作区时提交，本次补齐 Enter 提交入口，移除固定 20ms 等待。`v0.10.0` 的 GitHub 发布测试中，点击另一标签触发改名时，`testClickingAnotherTabCommitsRenameBeforeEditedItemIsRebuilt` 仍使用固定 20ms 等待，曾读到旧标题。现在这条用例和回车提交共用 `waitForRenameCommit()`，均在主队列处理完回调后检查。缩略图回滚测试允许 `NSCache` 回收离屏图片，检查已恢复图片与待渲染页的对应关系，并等待缺失图片恢复完整。

2026-10-23 验证：设置 `SEREIN_REFERENCE_TEST_PDF` 后完整 `just test` 通过，685 项 XCTest、247 项 Swift Testing，0 失败、0 跳过；真实 PDF 的 73 个引用预览通过。

## 7. 已完成里程碑(概览)

| 里程碑 | 状态 | 要点 |
|---|---|---|
| M1 MVP 骨架 | ✅ | 三栏、`DocumentStore`、tab 双模式、outline、会话恢复 |
| M2 阅读体验 | ✅ | 六种阅读模式、适应宽度、搜索、最近文件、阅读位置持久化、快捷键系统 |
| M3 高亮批注 | ✅ | 选区 + 键盘 `a` 高亮、`D` 删除、手动 / 自动保存、默认粉色 |
| M4 夜间与打磨 | ✅ | `ThemeManager`、反色夜间、压缩标题栏、视觉减重 |
| M5 设置与收口 | ✅ | 设置窗口(默认阅读模式 / fit-width / 自动保存策略);综合验收通过 |
| M6 体验打磨 | ✅ | plain 快捷键菜单可见、全览 grid、find bar、历史栈、Vim 翻页、缩放、页跳转、左右互换、高亮 undo;真实 PDF 手测与 200+ 页缩略图验证通过 |
| M7 搜索强化与对比阅读 | ✅ | 右栏 Search 面板、This Document / All Open、同窗分屏、多窗口、窗口级持久化、搜索与分屏状态测试补齐 |
| M8 批注深度化 | ✅ | 右栏 Annotations、评论编辑、Markdown / Plain / JSON 导出、Shortcuts 页、`none` 清空绑定;开发 + 手测通过 |
| M9 最近文件启动器 | ✅ | Spotlight 风格 recent-files palette,搜索 / 空格多选 / 回车打开 / 底部操作提示;开发 + 手测通过 |
| M10–M10.13 体验扩展 | ✅ | Framing、连续阅读、PDF 库、热重载、切换提示、绿灯窗口、空白 tab、路径复制、浏览器式分屏、Go to Page 焦点等;开发 + 手测通过 |
| M14 窗口工作流交互 | ✅ | PDF 跨已有窗口菜单 / 拖拽移动、热重载实时页码、左右 / 上下分屏、侧栏空白拖窗、左右物理 Command 数字键 |
| M15 阅读聚焦 | ✅ | `F` 鼠标跟随聚焦、`Option+F` 窗口调节、Settings 默认宽高、双栏半页模式、单路径圆角遮罩与暗色增强 |
| 阅读功能 71–83 | ✅ | 已确认范围完成;工作区 / 嵌套分屏 / 预览 / 翻译 / 导航 / 页码,846 项测试通过;72 暂缓,81 沿用现有能力;见 [完成记录](docs/archive/reader-workspaces-71-83-20260922.md) |

已完成细项以 commit 历史、[CHANGELOG.md](CHANGELOG.md) 与 [docs/archive/](docs/archive/) 为准;活 [TASKS.md](TASKS.md) 只跟踪未完成项。

## 8. 待开发里程碑

执行勾选见 [TASKS.md](TASKS.md);工程债见 [REVIEW.md](REVIEW.md)。

### 8.1 Milestone 11(长期预研):扩展生态

只产出**设计决策 + 最小 PoC**,不承诺全量实现。

- 扩展机制 RFC:进程内 Swift 插件 / URL scheme / 外部 CLI / WebKit 壳 的候选比较
- PoC:若决策继续,把"导出高亮"重写为首个插件
- Serein Extension API 草稿
- 风险评估:沙箱、上架(若走 MAS)、维护成本;若推迟,说明"为什么现在不做"

### 8.2 M12 空窗体验收尾 ✅

- `M12-010`–`M12-014` 已完成。空窗隐藏侧栏和标题栏工具，打开文档后恢复布局。
- 暂缓项(`M12-D002`–`D006`)见 TASKS,有明确触发条件再开

### 8.3 Milestone 13.1 网站后续

- 官网支持中英文和明暗主题，首页可切换阅读、分屏、批注、引用预览和主题示例。使用指南覆盖安装、快捷键、分屏、高亮配色、PDF 编辑、合并、整理与导出。中文内容与 `docs/guide.md` 同步。首页和指南各有独立的 Open Graph 与 X 分享图。
- 官网首页 `#film` 提供 34 秒介绍和 17 秒分屏演示（`#split-demo`）。首屏弹窗复用介绍视频，使用指南第 5 节复用分屏视频。播放器按需加载，同页只播放一段视频。关闭弹窗时停止播放。
- `wrangler.website.jsonc` 将两段 MP4 的请求交给 `Website/video-worker.js` 处理字节范围，支持首次播放时拖动进度条。README 保留介绍视频的 GitHub 附件，分屏演示链接到官网。Git 只跟踪网页播放版和预览图。母版、录屏和制作脚本保存在本地 `video/`，分屏成片在 `Master/Split-View/`，工程在 `Project/Split-View/`，重制方法见本机 `video/README.md`。
- GitHub Actions 检查网站。Cloudflare Workers Builds 在 `main` 的 `Website/**`、`Scripts/check-website.py` 或 `wrangler.website.jsonc` 更新时自动检查并部署到 `https://serein.yfff.me/`。`.assetsignore` 仅发布首页、指南与资源。

### 8.4 多主题预设与自定义背景 ✅

- 已实现 17 套浅色 / 28 套深色主题、跨明暗组搜索与实时预览及明暗独立的纸面 / 窗口背景覆盖；保留 `Mode + Light Theme + Dark Theme` 模型。
- 原设计记录：[docs/theme-presets-plan.md](docs/archive/theme-presets-plan.md)。

### 8.5 工程债(摘要)

- 中期:拆 `AppDelegate`;继续拆 `ReaderViewController` 的 scale / viewport / overview 与 `DocumentStore` 的 tab / annotation / persistence;config 表驱动

## 9. 风险

| 风险 | 策略 |
|---|---|
| 夜间模式对 `PDFView` 内部视图层级的依赖 | 保持轻量反色方案,不自研渲染管线;`PDFKitPrivateViewSentinelTests` 对 `ContentBackgroundView` / `PDFPageView` 做升级哨兵 |
| 多文档状态污染 | 状态严格挂 `DocumentSession`,视图层无业务状态 |
| 双 tab 模式分叉 | 共享同一套 `DocumentStore` 与切换命令 |
| 批注写回失败 | 保留 dirty + 显式提示,不静默 |
| 侧栏职责膨胀 | 文档管理与文档内导航分别由独立控制器负责，位置和分区由宿主控制器管理。 |
| UI 过早打磨 | 主路径优先于视觉;新功能进 M7+ |
| config schema 四清单漂移 | `requiredKeys` 自愈 + default/render/required 一致性单测;根治见 [REVIEW.md](REVIEW.md) §5.2 表驱动 |
| 工程债与路线 | 亮点 / 短板 / 改进清单以 [REVIEW.md](REVIEW.md) 为权威;执行勾选同步 [TASKS.md](TASKS.md) |

### 9.1 GitHub Actions

- `tests.yml` 在涉及阅读器代码、测试或构建输入的 PR 和 `main` 推送时运行 `Scripts/test.sh`，也支持手动运行。同一分支的新任务取消过期测试。失败时保留两套测试日志 7 天。
- 本地发布仍按 `AGENTS.md` 完成测试与 DMG 检查。`release.yml` 在版本标签推送时核对标签、版本和变更日志，构建并挂载 DMG，检查应用标识、版本、构建号、arm64 架构、签名、可执行文件与 Applications 链接。全量测试独立运行，不阻塞标签打包。
- 发布任务在 Ubuntu 上读取同一次构建产出的 DMG 和说明，只有该任务持有仓库写权限。上传失败可在 7 天内仅重试发布任务。手动运行默认只打包。恢复已有标签的发布时，在 `main` 运行并填写 `release_tag`，按标签取源码。

## 10. 开发约束

日常开发使用 `just run`。`just install` 使用保留 `-O` 与 Release 条件编译行为的增量构建，独立缓存位于 `.build/install`；关闭全模块优化，以便按文件重新编译。`just build`、`just install release`、`just dmg` 和 `just ship` 使用完整 Release 优化。本地增量构建使用 SwiftPM 的 native 后端，当前工具链会显示弃用提示。

构建验证：项目副本中对同一阅读器源文件做相同改动，完整 Release 构建耗时 30.9 秒，增量构建 3.2 秒；新本地缓存首次构建并安装 31.9 秒，无改动再次安装 4.2 秒。本地及完整 Release 应用包的代码签名、安装副本一致性、脚本语法和命令路由均已验证。

图片复制与右键菜单验证（2026-10-30）：完整 `just test` 通过 720 项 XCTest（真实样本项默认跳过）与 250 项 Swift Testing；另指定本机原始论文补跑样本项，73 个引用预览及阅读器导航通过。覆盖图片解析、区域渲染、框选交互、45 套主题切换、复制权限、菜单源对象绑定、键盘与导航历史。

1. 先结构正确,再视觉精致。
2. 不为未来假设场景预埋抽象。
3. 不写 fallback、不写兼容层。
4. 优先系统原生能力:`AppKit`、`PDFKit`、`NSOutlineView`、`NSSplitViewController`。
5. 任何改动回同步本文件;边做边漂移的决策要回头写进来。
6. 状态管理落在 `DocumentStore` / `DocumentSession`,不散到视图层。
7. 垂直 tab 与水平 titlebar tab 必须共享同一套文档切换命令与状态模型。
