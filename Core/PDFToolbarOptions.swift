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
