import AppKit

/// The outer split always has the same three items. Only their contents move.
struct SidebarArrangement: Equatable {
    let navigator: NavigatorPosition
    let stacked: Bool
    var documents: NavigatorPosition { stacked ? navigator : navigator.opposite }

    @MainActor
    init(store: DocumentStore, windowID: UUID) {
        navigator = store.navigatorPosition(in: windowID)
        stacked = store.tabPresentationMode(in: windowID) == .verticalSidebar && store.stacksSidebars(in: windowID)
    }
}

final class SidebarHostController: NSViewController {
    private var stack: ReaderSplitHostView?
    var onFractionChanged: ((CGFloat) -> Void)?

    override func loadView() {
        view = NSView()
        view.clipsToBounds = true
    }

    func clear() {
        stack?.removeFromSuperview()
        stack = nil
        for child in children {
            child.view.removeFromSuperview()
            child.removeFromParent()
        }
    }

    func show(_ controllers: [NSViewController], in windowID: UUID, tabsFraction: CGFloat?) {
        controllers.forEach { addChild($0) }
        if controllers.count == 2 {
            let split = ReaderSplitHostView(id: windowID, layout: .stacked, ratio: tabsFraction ?? 0.35)
            split.identifier = NSUserInterfaceItemIdentifier("stackedSidebars")
            split.firstMinimumSize = NSSize(width: 0, height: 84)
            split.secondMinimumSize = NSSize(width: 0, height: 112)
            split.onRatioChanged = { [weak self] _, ratio in self?.onFractionChanged?(ratio) }
            split.onResetRatio = { [weak self, weak split] _ in
                guard let split else { return }
                split.ratio = 0.5
                split.resizeSubviews(withOldSize: split.bounds.size)
                self?.onFractionChanged?(split.ratio)
            }
            stack = split
            split.frame = view.bounds
            view.addSubview(split)
            NSLayoutConstraint.activate([
                split.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                split.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                split.topAnchor.constraint(equalTo: view.topAnchor),
                split.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            ])
            split.install(first: controllers[0].view, second: controllers[1].view)
        } else if let child = controllers.first {
            child.view.translatesAutoresizingMaskIntoConstraints = true
            child.view.autoresizingMask = [.width, .height]
            child.view.frame = view.bounds
            view.addSubview(child.view)
        }
    }
}
