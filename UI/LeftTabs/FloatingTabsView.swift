import AppKit

/// Borrows the collapsed tab list, retaining its selection, drag actions and menus.
final class FloatingTabsView: GlassSurfaceView {
    private weak var originalHost: NSView?
    private weak var list: NSView?
    private weak var split: SplitViewController?
    private var pending: DispatchWorkItem?

    override init(frame: NSRect) {
        super.init(frame: frame)
        identifier = .init("floatingDocumentTabs")
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func mouseEntered(with event: NSEvent) { pending?.cancel() }
    override func mouseExited(with event: NSEvent) { scheduleDismissal() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshChromeColors()
    }

    func refreshChromeColors() {
        guard let split else { return }
        applyGlass(split.documentStore.appConfiguration.layout.usesGlass, radius: 14)
    }

    func scheduleDismissal() {
        pending?.cancel()
        guard superview != nil else { return }
        let work = DispatchWorkItem { [weak self] in self?.dismiss() }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: work)
    }

    func hover(_ button: NSButton, in split: SplitViewController) {
        pending?.cancel()
        guard superview == nil else { return }
        let work = DispatchWorkItem { [weak self, weak split, weak button] in
            guard let self, let split, let button, button.window?.isKeyWindow == true,
                  !button.isHiddenOrHasHiddenAncestor, !split.isApplyingSidebarLayout else { return }
            self.present(in: split)
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.32, execute: work)
    }

    func present(in split: SplitViewController) {
        let store = split.documentStore
        let id = split.windowID
        guard superview == nil, !store.isLeftSidebarVisible(in: id),
              store.tabPresentationMode(in: id) == .verticalSidebar, store.sessionCount(in: id) > 0 else { return }
        let workspace = split.readerWorkspaceViewController
        let host = split.view
        let tabs = split.verticalTabsViewController
        let onLeft = SidebarArrangement(store: store, windowID: id).documents == .left
        let width = min(max(180, store.sidebarWidths(in: id).left), host.bounds.width - 16)
        let height = min(CGFloat(store.sessionCount(in: id)) * TabChrome.sidebarRowHeight + 14, host.bounds.height - 52)
        guard width > 0, height > 0, !workspace.isPresentationEnabled, !workspace.isOverviewPresentationActive else { return }
        let y = host.isFlipped ? 36 : host.bounds.height - height - 36
        frame = NSRect(x: onLeft ? 8 : host.bounds.width - width - 8, y: y, width: width, height: height)
        autoresizingMask = [onLeft ? .maxXMargin : .minXMargin, host.isFlipped ? .maxYMargin : .minYMargin]
        self.split = split
        host.addSubview(self, positioned: .above, relativeTo: nil)
        originalHost = tabs.view.superview
        list = tabs.view
        tabs.view.removeFromSuperview()
        tabs.view.translatesAutoresizingMaskIntoConstraints = true
        tabs.view.autoresizingMask = [.width, .height]
        tabs.view.frame = bounds
        addSubview(tabs.view)
        tabs.revealActiveTabForTransition()
        refreshChromeColors()
    }

    func dismiss() {
        pending?.cancel()
        pending = nil
        if let list, list.superview === self {
            list.removeFromSuperview()
            if let originalHost {
                list.frame = originalHost.bounds
                originalHost.addSubview(list)
            }
        }
        split = nil
        originalHost = nil
        list = nil
        removeFromSuperview()
    }
}
