(() => {
  const strings = {
    en: {
      "nav.skip": "Skip to content",
      "nav.label": "Main navigation",
      "nav.home": "Home",
      "nav.showcase": "Showcase",
      "nav.features": "Features",
      "nav.themes": "Themes",
      "nav.shortcuts": "Shortcuts",
      "nav.guide": "Guide",
      "nav.download": "Download",
      "hero.pill": "Native macOS · Swift & AppKit · Free & Open Source",
      "hero.title": "Room to <em>read.</em>",
      "hero.intro": "A quiet, fast PDF reader for papers and books. Compare pages in nested splits, preview citations in place, annotate directly into your PDF, and read in 45 curated themes.",
      "hero.github": "View on GitHub",
      "film.watch": "Watch intro",
      "film.watchSplit": "Watch split view demo",
      "film.close": "Close video",
      "film.title": "Serein in 34 seconds",
      "film.split": "Split view in 17 seconds",
      "film.link": "Videos",
      "stage.label": "Product views",
      "stage.tab.read": "Reading & Outline",
      "stage.tab.split": "Split Views",
      "stage.tab.notes": "Annotations",
      "stage.tab.preview": "Link Previews",
      "stage.read.alt": "Serein showing a technical report with vertical tabs and a live outline sidebar",
      "stage.read.caption": "Immersive reading with vertical or titlebar tabs, live outline search, and Comfortable panels.",
      "stage.split.alt": "Serein displaying two papers side by side with numbered split panes and independent page counters",
      "stage.split.caption": "Drag a PDF tab to any edge of a pane to split it. Drop it in the center to replace the PDF.",
      "stage.notes.alt": "Serein showing multi-color highlights and comments in the annotation sidebar with horizontal titlebar tabs",
      "stage.notes.caption": "Soft pink, yellow, and green highlights with inline comments stored in your PDF and ready to export.",
      "stage.preview.alt": "Serein displaying a floating reference preview popover over a clicked citation link",
      "stage.preview.caption": "Click any internal citation to inspect the target in a resizable, pinnable preview—or split it right beside you.",
      "features.eyebrow": "Designed for deep reading",
      "features.title": "Everything you need, out of your way.",
      "features.lead": "Built purely with Swift, AppKit, and PDFKit so windows open fast, scroll smoothly, and behave like a real Mac app.",
      "feature.tabs.title": "Sidebar or titlebar tabs",
      "feature.tabs.body": "Place the navigator on either side. Keep tabs across the top, opposite the navigator, or stacked above it. Each window remembers its layout.",
      "feature.splits.title": "Split view",
      "feature.splits.body": "Compare PDFs or two parts of the same paper. Drag the page counter to move or swap panes. Expand one pane and return to the same layout.",
      "feature.notes.title": "PDF-native annotations",
      "feature.notes.body": "Highlight, underline, strike through, and leave comments right beside passages. Save directly into the PDF or export Markdown, JSON, and Clean Copies.",
      "feature.lookup.title": "Link previews & translation",
      "feature.lookup.body": "Preview internal citations in a pinnable window. Select text and press T for Apple Chinese–English translation, dictionary pronunciation, and one-click note saving.",
      "feature.tools.title": "Precision reading tools",
      "feature.tools.body": "Fit to text width with optional horizontal lock, follow your cursor with a focus band, copy embedded images or drag-selected areas, and browse Book or Overview layouts.",
      "feature.workflow.title": "Built for research workflows",
      "feature.workflow.body": "Auto-reload PDFs as LaTeX or Typst compiles, present full screen with a pen and laser pointer, search across open papers, and jump anywhere from the command palette.",
      "themes.eyebrow": "45 curated presets · Light & Dark",
      "themes.title": "Read in your own light.",
      "themes.lead": "Pick independent light and dark presets, customize page and window colors separately, and switch between Compact, Comfortable, and macOS Liquid Glass.",
      "themes.label": "Theme presets",
      "themes.preset.normal": "Normal Light",
      "themes.preset.dawn": "Rose Pine Dawn",
      "themes.preset.moon": "Rose Pine Moon",
      "themes.preset.settings": "Appearance Settings",
      "themes.normal.alt": "Serein in Normal Light theme",
      "themes.dawn.alt": "Serein in Rose Pine Dawn warm paper theme",
      "themes.moon.alt": "Serein in Rose Pine Moon dark theme",
      "themes.settings.alt": "Serein Appearance settings showing side-by-side light and dark theme previews and custom color pickers",
      "themes.fact1.title": "17 Light · 28 Dark",
      "themes.fact1.body": "Follows macOS automatically or flips on demand with I.",
      "themes.fact2.title": "Custom Page & Window",
      "themes.fact2.body": "Tune paper tint and chrome independently without altering PDF files.",
      "themes.fact3.title": "Compact & Comfortable",
      "themes.fact3.body": "Edge-to-edge or soft inset panels, with optional macOS 26 Liquid Glass.",
      "shortcuts.eyebrow": "Keyboard-first",
      "shortcuts.title": "Fast without reaching for the mouse.",
      "shortcuts.guide": "Read the full user guide",
      "shortcuts.group.reading": "Reading & Splits",
      "shortcuts.group.notes": "Annotations & Lookup",
      "shortcuts.group.tools": "Navigation & Modes",
      "shortcuts.turn": "Next / previous page",
      "shortcuts.fit": "Fit page / text width",
      "shortcuts.lock": "Horizontal pan lock / global",
      "shortcuts.split": "Split right / below",
      "shortcuts.zoomPane": "Expand pane / restore layout",
      "shortcuts.sidebars": "Toggle document sidebar / navigator",
      "shortcuts.tabmode": "Sidebar / titlebar tabs",
      "shortcuts.markup": "Highlight / underline / strike",
      "shortcuts.comment": "Add or edit comment",
      "shortcuts.translate": "Translate selection",
      "shortcuts.outline": "Filter outline",
      "shortcuts.search": "Find in current / open PDFs",
      "shortcuts.save": "Save annotations to PDF",
      "shortcuts.palette": "Command palette",
      "shortcuts.recent": "Recent documents",
      "shortcuts.mru": "Switch open PDFs",
      "shortcuts.focus": "Reading focus band",
      "shortcuts.flip": "Temporary light / dark",
      "shortcuts.present": "Presentation mode",
      "questions.eyebrow": "FAQ",
      "questions.title": "A few practical things.",
      "faq.requirements.question": "Will it run on my Mac?",
      "faq.requirements.answer": "Serein requires an Apple silicon Mac running macOS 14 or later. Selection translation uses Apple’s translation framework and requires macOS 15 or later. Liquid Glass styling is available on macOS 26 and later.",
      "faq.install.question": "How do I install it?",
      "faq.install.answer": "Open the downloaded DMG and drag Serein into Applications. Releases are not notarized yet. If macOS blocks the first launch, open System Settings → Privacy & Security → Open Anyway.",
      "faq.install.help": "Apple’s installation guide",
      "faq.files.question": "Where are my highlights and comments saved?",
      "faq.files.answer": "When you save with ⌘S (or auto-save), highlights and comments are written directly into the PDF using standard annotations. You can also export notes as Markdown, plain text, or JSON, or export a Clean Copy without annotations.",
      "faq.reload.question": "Does it work with LaTeX and Typst?",
      "faq.reload.answer": "Yes. Serein watches open PDFs for external updates and reloads cleanly while keeping your current page and scroll position. Unsaved annotation edits are protected from being overwritten.",
      "faq.price.question": "Is Serein free and open source?",
      "faq.price.answer": "Yes. Serein is free and open source under the MIT license, with both English and Chinese interfaces built in. Browse the source, file issues, or contribute on GitHub.",
      "download.title": "Your next good read.",
      "download.body": "Open a PDF. Settle in.",
      "download.label": "Download for Mac",
      "download.requirements": "macOS 14+ · Apple silicon · MIT",
      "download.releases": "Release notes & all downloads",
      "footer.source": "Source",
      "footer.feedback": "Feedback",
      "footer.changelog": "Changelog",
      "theme.light": "Switch to light theme",
      "theme.dark": "Switch to dark theme",
      "meta.title": "Serein · A PDF reader for Mac",
      "meta.description": "A focused native PDF reader for Mac with nested splits, link previews, PDF-native annotations, 45 themes, and keyboard navigation. Free and open source.",
      "guide.toc.label": "Table of contents",
      "guide.toc.title": "On this page",
      "guide.toc.start": "1. Getting Started",
      "guide.toc.tabs": "2. Tabs & Windows",
      "guide.toc.reading": "3. Reading & Zoom",
      "guide.toc.links": "4. Links & Modifier Clicks",
      "guide.toc.splits": "5. Split view",
      "guide.toc.annotations": "6. Annotations & Copy",
      "guide.toc.tools": "7. Outline, Search & Tools",
      "guide.toc.appearance": "8. Themes & Layout",
      "guide.toc.workflow": "9. Workflow & Config",
      "guide.eyebrow": "Documentation",
      "guide.title": "Serein User Guide",
      "guide.lead": "A complete walk-through from your first PDF to modifier-click link previews, nested splits, annotations, and keyboard workflows.",
      "guide.backHome": "Back to overview",
      "meta.guide.title": "User Guide · Serein",
      "meta.guide.description": "From-scratch guide to Serein for Mac: installation, tabs, nested splits, modifier-click link previews, annotations, themes, and configuration.",
    },
    zh: {
      "nav.skip": "跳至正文",
      "nav.label": "主导航",
      "nav.home": "首页",
      "nav.showcase": "界面",
      "nav.features": "功能",
      "nav.themes": "主题",
      "nav.shortcuts": "快捷键",
      "nav.guide": "使用指南",
      "nav.download": "下载",
      "hero.pill": "原生 macOS · Swift 与 AppKit · 免费开源",
      "hero.title": "专心<em>读下去。</em>",
      "hero.intro": "安静、轻快的 Mac PDF 阅读器。支持嵌套分屏对照、引用链接悬浮预览、标准 PDF 批注与 45 套精选主题，专为论文和长文精读打磨。",
      "hero.github": "查看 GitHub",
      "film.watch": "观看介绍视频",
      "film.watchSplit": "观看分屏演示",
      "film.close": "关闭视频",
      "film.title": "34 秒了解 Serein",
      "film.split": "17 秒看分屏操作",
      "film.link": "视频",
      "stage.label": "功能界面展示",
      "stage.tab.read": "阅读与目录",
      "stage.tab.split": "嵌套分屏",
      "stage.tab.notes": "批注与评论",
      "stage.tab.preview": "引用预览",
      "stage.read.alt": "Serein 展示技术报告，左侧为垂直标签栏，右侧为实时目录侧栏",
      "stage.read.caption": "沉浸式阅读体验，支持垂直或标题栏标签、实时目录检索与 Comfortable 圆角面板。",
      "stage.split.alt": "Serein 左右分屏对照两篇论文，标签和页码带有对应窗格编号",
      "stage.split.caption": "把 PDF 标签拖到窗格边缘即可分屏，拖到中央可替换该窗格的文档。",
      "stage.notes.alt": "Serein 展示柔和粉、黄、绿多色高亮与右侧评论流，顶部为紧凑水平标题栏标签",
      "stage.notes.caption": "柔和粉、黄、绿高亮搭配就地评论，直接写入标准 PDF，也支持导出多种笔记格式。",
      "stage.preview.alt": "Serein 在点击论文引用链接后弹出可调整大小和固定的悬浮预览窗口",
      "stage.preview.caption": "单击任意文内引用即可就地展开悬浮预览，支持固定、调整大小或一键向右分屏。",
      "features.eyebrow": "为深度阅读而生",
      "features.title": "趁手的工具，恰到好处。",
      "features.lead": "纯 Swift、AppKit 与 PDFKit 原生构建，启动快、滚动跟手，一切交互都符合 Mac 直觉。",
      "feature.tabs.title": "垂直与水平标签自由切换",
      "feature.tabs.body": "导航栏可放在任一侧，标签页可放在顶栏、导航栏对侧或上方。每个窗口独立记住布局。",
      "feature.splits.title": "分屏阅读",
      "feature.splits.body": "对照阅读多份 PDF 或同一篇论文的不同章节。拖动页码可移动或交换窗格，临时放大后可恢复原布局。",
      "feature.notes.title": "标准 PDF 批注与导出",
      "feature.notes.body": "支持高亮、下划线、删除线与评论卡片，直接写回源 PDF。可一键导出 Markdown、纯文本、JSON 或无批注纯净副本。",
      "feature.lookup.title": "引用预览与选区翻译",
      "feature.lookup.body": "点击内链即可预览目标条目或图表；选中文字按 T 调用 Apple 中英互译与词典发音，译文可直接写入批注。",
      "feature.tools.title": "精细化论文精读工具",
      "feature.tools.body": "文本宽度自适应与水平锁定、跟随鼠标的阅读聚焦带、书籍与全览网格模式，以及右键高清复制嵌入图片与框选区域。",
      "feature.workflow.title": "顺畅衔接科研与写作流",
      "feature.workflow.body": "监听 LaTeX / Typst 编译自动热重载并保持阅读位置；全屏演讲配备画笔与激光笔；支持本地 PDF 库与 ⇧⌘P 命令面板。",
      "themes.eyebrow": "45 套精选主题 · 明暗双体系",
      "themes.title": "调成你舒服的光线。",
      "themes.lead": "浅色与深色各自独立选配主题，支持单独自定义纸面与窗口底色，并自由切换 Compact、Comfortable 与 macOS Liquid Glass。",
      "themes.label": "主题预设预览",
      "themes.preset.normal": "默认浅色",
      "themes.preset.dawn": "Rose Pine Dawn",
      "themes.preset.moon": "Rose Pine Moon",
      "themes.preset.settings": "外观设置窗口",
      "themes.normal.alt": "Serein 默认浅色主题界面",
      "themes.dawn.alt": "Serein Rose Pine Dawn 暖纸主题界面",
      "themes.moon.alt": "Serein Rose Pine Moon 深色主题界面",
      "themes.settings.alt": "Serein 外观设置窗口，并排展示浅色与深色主题预览及自定义色井",
      "themes.fact1.title": "17 套浅色 · 28 套深色",
      "themes.fact1.body": "自动跟随系统明暗切换，也能随时按 I 临时反转。",
      "themes.fact2.title": "纸面与窗口独立配色",
      "themes.fact2.body": "按喜好微调纸面与侧栏色调，完全不改动源 PDF 文件。",
      "themes.fact3.title": "Compact 与 Comfortable",
      "themes.fact3.body": "支持贴边或柔和圆角留白面板，macOS 26+ 可启用 Liquid Glass。",
      "shortcuts.eyebrow": "键盘优先",
      "shortcuts.title": "手不离键盘，流畅掌控。",
      "shortcuts.guide": "查看完整使用指南",
      "shortcuts.group.reading": "阅读与分屏",
      "shortcuts.group.notes": "批注与检索",
      "shortcuts.group.tools": "导航与模式",
      "shortcuts.turn": "下一页 / 上一页",
      "shortcuts.fit": "适应页宽 / 文本宽度",
      "shortcuts.lock": "当前 / 全局水平锁定",
      "shortcuts.split": "向右 / 向下分屏",
      "shortcuts.zoomPane": "放大窗格 / 恢复布局",
      "shortcuts.sidebars": "显隐文档栏 / 导航栏",
      "shortcuts.tabmode": "垂直 / 水平标签",
      "shortcuts.markup": "高亮 / 下划线 / 删除线",
      "shortcuts.comment": "添加或编辑评论",
      "shortcuts.translate": "翻译选中文字",
      "shortcuts.outline": "筛选目录",
      "shortcuts.search": "当前 / 跨文档搜索",
      "shortcuts.save": "保存批注到 PDF",
      "shortcuts.palette": "命令面板",
      "shortcuts.recent": "最近文档启动器",
      "shortcuts.mru": "切换已打开 PDF",
      "shortcuts.focus": "阅读聚焦遮罩",
      "shortcuts.flip": "临时切换明暗",
      "shortcuts.present": "全屏演讲模式",
      "questions.eyebrow": "常见问题",
      "questions.title": "开始之前，你可能想知道。",
      "faq.requirements.question": "我的 Mac 能运行吗？",
      "faq.requirements.answer": "需要搭载 Apple 芯片、运行 macOS 14 或更新系统的 Mac。选区翻译依赖 Apple 系统翻译框架，需要 macOS 15+；Liquid Glass 外观在 macOS 26+ 可用。",
      "faq.install.question": "如何安装与首次打开？",
      "faq.install.answer": "打开下载的 DMG，将 Serein 拖入「应用程序」。目前版本尚未公证，首次打开若遇系统提示，请前往「系统设置 → 隐私与安全性 → 仍要打开」。",
      "faq.install.help": "查看 Apple 官方说明",
      "faq.files.question": "高亮和评论保存在哪里？",
      "faq.files.answer": "按 ⌘S 或触发自动保存后，批注会以标准格式直接写入源 PDF，其他阅读器也能正常读取。你还可以导出为 Markdown、纯文本、JSON，或导出移除批注的纯净副本。",
      "faq.reload.question": "配合 LaTeX / Typst 写作好用吗？",
      "faq.reload.answer": "支持文件监听热重载：外部编译生成新 PDF 后自动原地刷新，保留当前页码与滚动位置；若当前有未保存批注，会自动保护内存改动不被覆盖。",
      "faq.price.question": "Serein 免费开源吗？",
      "faq.price.answer": "完全免费，基于 MIT 协议开源，内置中英文双语界面并支持热切换。欢迎在 GitHub 查阅源码、提交建议或参与贡献。",
      "download.title": "打开下一篇，慢慢读。",
      "download.body": "从一份 PDF 开始。",
      "download.label": "下载 Mac 版",
      "download.requirements": "macOS 14+ · Apple 芯片 · MIT",
      "download.releases": "更新记录与全部下载",
      "footer.source": "源代码",
      "footer.feedback": "反馈问题",
      "footer.changelog": "更新日志",
      "theme.light": "切换到浅色主题",
      "theme.dark": "切换到深色主题",
      "meta.title": "Serein · Mac 上的原生 PDF 阅读器",
      "meta.description": "专心读下去。Mac 原生 PDF 阅读器，支持嵌套分屏、引用预览、标准批注、45 套主题与键盘导航。免费开源。",
      "guide.toc.label": "页面目录",
      "guide.toc.title": "本页目录",
      "guide.toc.start": "1. 安装与初次上手",
      "guide.toc.tabs": "2. 标签与多窗口",
      "guide.toc.reading": "3. 翻页与缩放锁定",
      "guide.toc.links": "4. 内链与修饰键点击",
      "guide.toc.splits": "5. 嵌套分屏对照",
      "guide.toc.annotations": "6. 批注、翻译与复制",
      "guide.toc.tools": "7. 目录、搜索与演示",
      "guide.toc.appearance": "8. 主题与面板布局",
      "guide.toc.workflow": "9. 工作流与配置",
      "guide.eyebrow": "使用文档",
      "guide.title": "Serein 从零使用指南",
      "guide.lead": "从安装打开第一份 PDF 开始，涵盖修饰键点链、引用悬浮预览、嵌套分屏、批注导出与快捷键配置。",
      "guide.backHome": "返回首页",
      "meta.guide.title": "使用指南 · Serein",
      "meta.guide.description": "Serein for Mac 从零上手指南：安装、标签多窗、修饰键点链预览、嵌套分屏、标准批注与主题配置。",
    },
  };

  const root = document.documentElement;
  const systemTheme = matchMedia("(prefers-color-scheme: dark)");
  const languageButton = document.querySelector("[data-lang-toggle]");
  const themeButton = document.querySelector("[data-theme-toggle]");
  let language = localStorage.getItem("serein-site-lang")
    || (navigator.language.startsWith("zh") ? "zh" : "en");
  let theme = localStorage.getItem("serein-site-theme");

  function renderTheme() {
    const dark = theme ? theme === "dark" : systemTheme.matches;
    root.dataset.theme = dark ? "dark" : "light";
    themeButton.setAttribute("aria-label", strings[language][dark ? "theme.light" : "theme.dark"]);
    themeButton.setAttribute("aria-pressed", String(dark));
    document.querySelector("meta[name='theme-color']").content = dark ? "#18171e" : "#f8f7f4";
    document.querySelectorAll("[data-dark-screenshot]").forEach((source) => {
      source.media = dark ? "all" : "not all";
    });
  }

  function renderLanguage() {
    root.lang = language;
    const copy = strings[language];
    document.querySelectorAll("[data-i18n]").forEach((element) => {
      element.textContent = copy[element.dataset.i18n];
    });
    // Only title strings with controlled <em> markup use data-i18n-html.
    document.querySelectorAll("[data-i18n-html]").forEach((element) => {
      element.innerHTML = copy[element.dataset.i18nHtml];
    });
    document.querySelectorAll("[data-i18n-attr]").forEach((element) => {
      const [attribute, key] = element.dataset.i18nAttr.split(":");
      element.setAttribute(attribute, copy[key]);
    });
    languageButton.textContent = language === "en" ? "中文" : "EN";
    languageButton.lang = language === "en" ? "zh" : "en";
    languageButton.setAttribute("aria-label", language === "en" ? "切换到中文" : "Switch to English");
    const isGuide = document.body.dataset.page === "guide";
    document.title = copy[isGuide ? "meta.guide.title" : "meta.title"];
    document.querySelector("meta[name='description']").content = copy[isGuide ? "meta.guide.description" : "meta.description"];
    renderTheme();
  }

  function bindFilm() {
    const videos = document.querySelectorAll("video");
    videos.forEach(video => {
      video.addEventListener("play", () => {
        videos.forEach(other => {
          if (other !== video) other.pause();
        });
      });
    });

    document.querySelectorAll(".film-frame").forEach(frame => {
      const video = frame.querySelector("video");
      const play = frame.querySelector(".film-play");
      video.controls = false;
      play.hidden = false;
      play.addEventListener("click", () => {
        play.hidden = true;
        video.controls = true;
        video.focus({ preventScroll: true });
        video.play();
      });
    });

    const dialog = document.querySelector("#film-dialog");
    if (!dialog) return;
    const popup = dialog.querySelector("video");
    document.querySelector(".watch-film").addEventListener("click", () => {
      dialog.showModal();
      popup.play();
    });
    dialog.querySelector(".film-close").addEventListener("click", () => dialog.close());
    dialog.addEventListener("click", event => {
      if (event.target === dialog) dialog.close();
    });
    dialog.addEventListener("close", () => popup.pause());
  }

  function bindGuideToc() {
    const links = Array.from(document.querySelectorAll(".guide-toc__nav a"));
    if (!links.length) return;
    const sections = links
      .map((link) => document.querySelector(link.getAttribute("href")))
      .filter(Boolean);

    function setActive(id) {
      links.forEach((link) => {
        link.classList.toggle("is-active", link.getAttribute("href") === `#${id}`);
      });
    }

    setActive(sections[0].id);
    if (!("IntersectionObserver" in window)) return;
    const observer = new IntersectionObserver(
      (entries) => {
        const visible = entries
          .filter((entry) => entry.isIntersecting)
          .sort((a, b) => a.boundingClientRect.top - b.boundingClientRect.top);
        if (visible.length) setActive(visible[0].target.id);
      },
      { rootMargin: "-76px 0px -65% 0px", threshold: 0 }
    );
    sections.forEach((section) => observer.observe(section));
  }

  function bindTabGroup(containerSelector, tabAttr, panelAttr) {
    const container = document.querySelector(containerSelector);
    if (!container) return;
    const tabs = Array.from(container.querySelectorAll(`[${tabAttr}]`));
    const panels = Array.from(container.querySelectorAll(`[${panelAttr}]`));

    function activate(targetKey) {
      tabs.forEach((tab) => {
        const active = tab.getAttribute(tabAttr) === targetKey;
        tab.classList.toggle("is-active", active);
        tab.setAttribute("aria-selected", String(active));
        tab.tabIndex = active ? 0 : -1;
      });
      panels.forEach((panel) => {
        const active = panel.getAttribute(panelAttr) === targetKey;
        panel.classList.toggle("is-active", active);
        panel.hidden = !active;
      });
    }

    tabs.forEach((tab, index) => {
      tab.tabIndex = tab.classList.contains("is-active") ? 0 : -1;
      tab.addEventListener("click", () => activate(tab.getAttribute(tabAttr)));
      tab.addEventListener("keydown", (event) => {
        let nextIndex = -1;
        if (event.key === "ArrowRight") nextIndex = (index + 1) % tabs.length;
        else if (event.key === "ArrowLeft") nextIndex = (index - 1 + tabs.length) % tabs.length;
        else if (event.key === "Home") nextIndex = 0;
        else if (event.key === "End") nextIndex = tabs.length - 1;
        if (nextIndex >= 0) {
          event.preventDefault();
          tabs[nextIndex].focus();
          activate(tabs[nextIndex].getAttribute(tabAttr));
        }
      });
    });
  }

  languageButton.addEventListener("click", () => {
    language = language === "en" ? "zh" : "en";
    localStorage.setItem("serein-site-lang", language);
    renderLanguage();
  });

  themeButton.addEventListener("click", () => {
    theme = root.dataset.theme === "dark" ? "light" : "dark";
    localStorage.setItem("serein-site-theme", theme);
    renderTheme();
  });

  systemTheme.addEventListener("change", () => {
    if (!theme) renderTheme();
  });

  bindTabGroup("[data-stage]", "data-stage-tab", "data-stage-panel");
  bindTabGroup("[data-theme-studio]", "data-preset-tab", "data-preset-panel");
  bindGuideToc();
  bindFilm();
  renderLanguage();
})();
