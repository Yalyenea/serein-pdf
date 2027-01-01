import Foundation

struct PDFToolbarOptions: Equatable, Sendable {
    enum Visibility: String, CaseIterable, Sendable {
        case automatic, always, hidden

        var title: String {
            switch self {
            case .automatic: L10n.text("Automatic", "自动显示")
            case .always: L10n.text("Always Show", "始终显示")
            case .hidden: L10n.text("Hide", "隐藏")
            }
        }
    }

    enum Edge: String, CaseIterable, Sendable {
        case top, bottom, left, right
        var isVertical: Bool { self == .left || self == .right }

        var title: String {
            switch self {
            case .top: L10n.text("Top", "顶部")
            case .bottom: L10n.text("Bottom", "底部")
            case .left: L10n.text("Left", "左侧")
            case .right: L10n.text("Right", "右侧")
            }
        }
    }

    var visibility: Visibility = .automatic
    var edge: Edge = .bottom

    func isVisible(usingTools: Bool) -> Bool {
        visibility == .always || (visibility == .automatic && usingTools)
    }
}

extension PDFToolbarOptions {
    mutating func apply(_ command: ShortcutCommand) {
        switch command {
        case .toolbarAutomatic: visibility = .automatic
        case .toolbarAlways: visibility = .always
        case .toolbarHidden: visibility = .hidden
        case .toolbarTop: edge = .top
        case .toolbarBottom: edge = .bottom
        case .toolbarLeft: edge = .left
        case .toolbarRight: edge = .right
        default: preconditionFailure("Expected a toolbar command")
        }
    }

    func isSelected(_ command: ShortcutCommand) -> Bool {
        var changed = self
        changed.apply(command)
        return changed == self
    }
}

extension ShortcutCommand {
    var toolbarLabel: String? {
        switch self {
        case .toolbarAutomatic: PDFToolbarOptions.Visibility.automatic.title
        case .toolbarAlways: PDFToolbarOptions.Visibility.always.title
        case .toolbarHidden: PDFToolbarOptions.Visibility.hidden.title
        case .toolbarTop: L10n.text("Dock at Top", "停靠在顶部")
        case .toolbarBottom: L10n.text("Dock at Bottom", "停靠在底部")
        case .toolbarLeft: L10n.text("Dock on Left", "停靠在左侧")
        case .toolbarRight: L10n.text("Dock on Right", "停靠在右侧")
        default: nil
        }
    }
}
