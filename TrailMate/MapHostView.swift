import AppKit
import SwiftUI

// Keeps the map as large as the space SwiftUI gives it, and hands SwiftUI's safe
// area on to MapKit, which places its controls and its centre by it. A floating
// control therefore reserves room without shrinking the map or its hit area.
final class MapHostView: NSView {
    let map = ContextMenuMapView()
    var onGeometryChange: (() -> Void)?
    var contentInsets = EdgeInsets() {
        didSet { if contentInsets != oldValue { needsLayout = true } }
    }
    private var laidOutInsets = EdgeInsets()

    override init(frame: NSRect) {
        super.init(frame: frame)
        addSubview(map)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        let resized = map.frame != bounds
        if resized { map.frame = bounds }

        // AppKit already reserves the title bar and the sidebar, and adds these
        // on top, so pass only what it is missing. The read has to come first:
        // MapKit misses a change to a safe area nobody has asked for yet.
        let total = map.safeAreaInsets
        let extra = map.additionalSafeAreaInsets
        let wanted = NSEdgeInsets(
            top: max(0, contentInsets.top - (total.top - extra.top)),
            left: max(0, contentInsets.leading - (total.left - extra.left)),
            bottom: max(0, contentInsets.bottom - (total.bottom - extra.bottom)),
            right: max(0, contentInsets.trailing - (total.right - extra.right))
        )
        if !NSEdgeInsetsEqual(wanted, extra) { map.additionalSafeAreaInsets = wanted }

        if resized || contentInsets != laidOutInsets {
            laidOutInsets = contentInsets
            onGeometryChange?()
        }
    }
}
