import Foundation

enum CommandSurface: String, CaseIterable, Sendable {
    case editingToolbar = "editing_toolbar"
    case readingToolbar = "reading_toolbar"
    case overviewToolbar = "overview_toolbar"
    case organizingToolbar = "organizing_toolbar"
    case selectionMenu = "selection_menu"
    case pageMenu = "page_menu"
    case imageMenu = "image_menu"
    case linkMenu = "link_menu"
    case annotationMenu = "annotation_menu"
    case colorMenu = "color_menu"
    case editorMenu = "editor_menu"
    case organizerMenu = "organizer_menu"
    case toolbarMenu = "toolbar_menu"
    case tabMenu = "tab_menu"
    case documentsMenu = "documents_menu"
    case navigatorMenu = "navigator_menu"
    case sidebarAnnotationMenu = "sidebar_annotation_menu"
    case splitMenu = "split_menu"

    var isToolbar: Bool {
        switch self {
        case .editingToolbar, .readingToolbar, .overviewToolbar, .organizingToolbar: true
        default: false
        }
    }

    var title: String {
        switch self {
        case .editingToolbar, .editorMenu: L10n.text("Editing", "编辑")
        case .readingToolbar: L10n.text("Reading", "阅读")
        case .overviewToolbar: L10n.text("All Pages Overview", "全部页面概览")
        case .organizingToolbar, .organizerMenu: L10n.text("Organize Pages", "整理页面")
        case .selectionMenu: L10n.text("Selected Text", "选中文字")
        case .pageMenu: L10n.text("Page", "页面空白处")
        case .imageMenu: L10n.text("Image", "图片")
        case .linkMenu: L10n.text("Link", "链接")
        case .annotationMenu: L10n.text("Annotation", "正文批注")
        case .colorMenu: L10n.text("Annotation Colors", "批注颜色")
        case .toolbarMenu: L10n.text("Toolbar", "工具栏")
        case .tabMenu: L10n.text("Document Tab", "文档标签页")
        case .documentsMenu: L10n.text("Tabs Button", "文档栏按钮")
        case .navigatorMenu: L10n.text("Navigator Button", "导航栏按钮")
        case .sidebarAnnotationMenu: L10n.text("Annotations Sidebar", "批注侧栏")
        case .splitMenu: L10n.text("Split Status Bar", "分屏状态栏")
        }
    }

    var commands: [ShortcutCommand] {
        switch self {
        case .editingToolbar:
            PDFMarkupTool.allCases.map(\.command) + [.pdfStyle, .deletePDFObject, .undoLastHighlight, .redoLastHighlight, .finishPDFEditing]
        case .readingToolbar:
            [.findInDocument, .zoomOut, .zoomIn, .fitWidth, .highlightSelection, .editPDF, .organizePages, .mergePDFs]
                + PDFMarkupTool.allCases.map(\.command)
        case .overviewToolbar:
            [.zoomOut, .zoomIn, .organizePages, .toggleAllPagesOverview]
        case .organizingToolbar, .organizerMenu:
            [.rotatePagesLeft, .rotatePagesRight, .insertBlankPage, .insertPDFPages, .extractPages, .deletePages,
             .undoLastHighlight, .redoLastHighlight, .finishOrganizing]
        case .selectionMenu:
            [.copySelection, .copyAsLaTeX, .translateSelection, .highlightSelection, .underlineSelection,
             .strikethroughSelection, .addComment, .copyArea, .sendContextToCodex]
        case .pageMenu: [.copyArea, .copyCurrentPageAsImage, .sendContextToCodex]
        case .imageMenu: [.copyImage, .copyArea]
        case .linkMenu: [.openLink, .copyLink, .copyArea]
        case .annotationMenu:
            [.copySnippet, .copyAsLaTeX, .addComment, .chooseHighlightColor, .removeHighlight, .copyArea]
        case .colorMenu: ShortcutCommand.highlightColors
        case .editorMenu:
            [.editPDFText, .pdfStyle, .deletePDFObject] + PDFMarkupTool.allCases.map(\.command)
                + [.undoLastHighlight, .redoLastHighlight, .finishPDFEditing]
        case .toolbarMenu:
            [.toolbarAutomatic, .toolbarAlways, .toolbarHidden, .toolbarTop, .toolbarBottom, .toolbarLeft, .toolbarRight]
        case .tabMenu:
            [.moveToWindow, .openContainingFolder, .openWith, .mergePDFs, .startContinuousReading, .exitContinuousReading]
        case .documentsMenu: [.useSidebarTabs, .useTitlebarTabs, .moveTabsToOtherSide]
        case .navigatorMenu: [.showOutline, .showPages, .showSearch, .showAnnotations, .moveNavigatorToOtherSide]
        case .sidebarAnnotationMenu: [.addComment, .copySnippet, .chooseHighlightColor, .removeHighlight]
        case .splitMenu: [.togglePaneZoom, .equalizeSplit, .closePane, .toggleReaderSplit]
        }
    }
}

struct CommandLayout: Equatable, Sendable {
    struct Item: Equatable, Sendable {
        let command: ShortcutCommand
        var isVisible: Bool
    }

    private static let defaults = Dictionary(uniqueKeysWithValues: CommandSurface.allCases.map { surface in
        (surface, surface.commands.map { command in
            Item(command: command, isVisible: surface != .readingToolbar || command.pdfTool == nil)
        })
    })
    private var custom: [CommandSurface: [Item]] = [:]

    func items(for surface: CommandSurface) -> [Item] {
        custom[surface] ?? Self.defaults[surface]!
    }

    func visible(_ surface: CommandSurface) -> [ShortcutCommand] {
        items(for: surface).compactMap { $0.isVisible ? $0.command : nil }
    }

    func isCustomized(_ surface: CommandSurface) -> Bool { custom[surface] != nil }

    mutating func reset(_ surface: CommandSurface) { custom[surface] = nil }

    mutating func setItems(_ items: [Item], for surface: CommandSurface) {
        custom[surface] = items == Self.defaults[surface] ? nil : items
    }

    subscript(surface: CommandSurface) -> [ShortcutCommand] {
        get { visible(surface) }
        set {
            let hidden = surface.commands.filter { !newValue.contains($0) }
            setItems(newValue.map { Item(command: $0, isVisible: true) }
                     + hidden.map { Item(command: $0, isVisible: false) }, for: surface)
        }
    }

    // A leading minus hides the item without losing its place when it is shown again.
    func serialized(_ surface: CommandSurface) -> String {
        let values = items(for: surface).map { item in
            "\"" + (item.isVisible ? "" : "-") + item.command.rawValue + "\""
        }
        return "[" + values.joined(separator: ", ") + "]"
    }

    mutating func parse(_ values: [String], for surface: CommandSurface) throws {
        var remaining = Set(surface.commands)
        let items = try values.map { value in
            let hidden = value.hasPrefix("-")
            guard let command = ShortcutCommand(rawValue: hidden ? String(value.dropFirst()) : value),
                  remaining.remove(command) != nil else {
                throw AppConfigurationError.invalidCommandLayout(surface.rawValue, value)
            }
            return Item(command: command, isVisible: !hidden)
        }
        setItems(items + Self.defaults[surface]!.filter { remaining.contains($0.command) }, for: surface)
    }
}

extension ShortcutCommand {
    private static let surfacesByCommand = CommandSurface.allCases.reduce(into: [ShortcutCommand: [CommandSurface]]()) { result, list in
        for command in list.commands { result[command, default: []].append(list) }
    }

    var surfaceSearchTerms: String {
        var terms: [String] = []
        if shortcutSection == .pdfTools { terms.append("PDF Tools PDF 工具") }
        if shortcutSection == .pdfToolbar { terms.append("PDF Toolbar PDF 工具栏") }
        for surface in Self.surfacesByCommand[self, default: []] {
            terms.append(surface.isToolbar ? "toolbar 工具栏" : "context menu right click 右键菜单")
            terms.append(surface.title)
        }
        return terms.joined(separator: " ")
    }
}
