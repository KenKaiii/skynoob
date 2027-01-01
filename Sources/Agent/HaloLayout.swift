import AppKit

package enum MicMode {
    case idle, starting, listening, working, typing, typedWork, reply, alert

    package var composer: Bool { self == .typing || self == .typedWork || self == .reply }
    package var canStop: Bool { self == .typedWork || self == .reply }

    package func presented(editing: Bool, hovering: Bool, warning: Bool) -> Self {
        guard self == .idle else { return self }
        if editing { return .typing }
        if warning { return .alert }
        return hovering ? .typing : .idle
    }

    fileprivate var pillWidth: CGFloat {
        switch self {
        case .listening, .typedWork: 104
        case .starting, .working: 94
        default: 0
        }
    }
}

package enum HaloLayout {
    package struct Control: Equatable {
        package let frame: CGRect
        package let orb: CGRect
        package let field: CGRect
        package let pill: CGRect
    }

    package enum Side: CaseIterable { case below, above, left, right }

    package static func clamp(_ frame: CGRect, to area: CGRect) -> CGRect {
        let w = min(frame.width, area.width), h = min(frame.height, area.height)
        return CGRect(x: max(area.minX, min(frame.minX.rounded(), area.maxX - w)),
                      y: max(area.minY, min(frame.minY.rounded(), area.maxY - h)), width: w, height: h)
    }

    // The lens and editor share a center just below the menu bar, unless the owner dragged the control.
    package static func home(in area: CGRect) -> CGPoint { CGPoint(x: area.midX, y: area.maxY - 30) }

    package static func control(_ mode: MicMode, at center: CGPoint, in area: CGRect) -> Control {
        let head = mode.composer ? CGSize(width: 268, height: 42) : CGSize(width: 60, height: 60)
        let pill = CGSize(width: mode.pillWidth, height: 30)
        let width = min(area.width, max(head.width, pill.width))
        let extra = pill.width == 0 ? 0 : pill.height + (mode.composer ? 6 : -7)
        let height = head.height + extra
        let origin = CGPoint(x: center.x - width / 2, y: center.y + head.height / 2 - height)
        let frame = clamp(CGRect(origin: origin, size: CGSize(width: width, height: height)), to: area)
        func centered(_ size: CGSize, y: CGFloat) -> CGRect {
            let w = min(width, size.width)
            return CGRect(x: (width - w) / 2, y: y, width: w, height: size.height)
        }
        let top = centered(head, y: extra)
        return Control(frame: frame, orb: mode.composer ? .zero : top, field: mode.composer ? top : .zero, pill: pill.width == 0 ? .null : centered(pill, y: 0))
    }

    // Reserve the same space for every tab. Long lists scroll below the fixed header.
    package static let menuSize = CGSize(width: 380, height: 428)
    package static func menuFrame(below item: CGRect, in visible: CGRect) -> CGRect {
        let area = visible.insetBy(dx: 8, dy: 6)
        let top = min(item.minY - 6, area.maxY)
        let width = min(menuSize.width, area.width), height = min(menuSize.height, max(0, top - area.minY))
        return clamp(CGRect(x: item.midX - width / 2, y: top - height, width: width, height: height), to: area)
    }

    package static func menuTab(_ index: Int, count: Int, in bounds: CGRect) -> CGRect {
        let track = bounds.insetBy(dx: 4, dy: 4)
        let gap: CGFloat = 6
        let step = (track.width + gap) / CGFloat(count)
        return CGRect(x: track.minX + CGFloat(index) * step, y: track.minY, width: step - gap, height: track.height)
    }

    package static func sessionRow(in bounds: CGRect, stampWidth: CGFloat) -> (title: CGRect, stamp: CGRect) {
        let line = bounds.insetBy(dx: 12, dy: (bounds.height - 18) / 2)
        let width = min(line.width, ceil(stampWidth))
        let stamp = CGRect(x: line.maxX - width, y: line.minY, width: width, height: line.height)
        let title = CGRect(x: line.minX, y: line.minY, width: max(0, stamp.minX - 12 - line.minX), height: line.height)
        return (title, stamp)
    }

    /// A list that grows by use shows its first few on a page it shares with other things, and the whole of it one row away.
    /// One over the limit is shown rather than hidden behind a row of its own.
    package static func first<T>(_ all: [T], _ limit: Int = 3) -> (shown: [T], more: Bool) {
        all.count <= limit + 1 ? (all, false) : (Array(all.prefix(limit)), true)
    }

    // AppKit coordinates, not capture pixels: a second screen can be left of or below zero.
    package static func place(_ size: CGSize, near mic: CGRect, in visible: CGRect, prefer: Side? = nil,
                              avoiding obstacles: [CGRect] = []) -> (frame: CGRect, side: Side) {
        let margin = min(12, visible.width / 8, visible.height / 8)
        let area = visible.insetBy(dx: margin, dy: margin)
        let w = min(size.width, area.width), h = min(size.height, area.height), gap: CGFloat = 14
        let centered = mic.midX - w / 2
        var best = (frame: CGRect.zero, side: Side.below), score: CGFloat = -1
        for side in Side.allCases {
            var frame = CGRect(x: centered, y: mic.midY - h / 2, width: w, height: h)
            switch side {
            case .below:
                frame.size.height = min(h, max(0, mic.minY - gap - area.minY))
                frame.origin.y = mic.minY - gap - frame.height
            case .above:
                frame.origin.y = mic.maxY + gap
                frame.size.height = min(h, max(0, area.maxY - frame.minY))
            case .left: frame.origin.x = min(mic.minX, obstacles.map(\.minX).min() ?? mic.minX) - gap - w
            case .right: frame.origin.x = max(mic.maxX, obstacles.map(\.maxX).max() ?? mic.maxX) + gap
            }
            frame = clamp(frame, to: area)
            guard !frame.isEmpty, !frame.intersects(mic.insetBy(dx: -8, dy: -8)) else { continue }
            let clear = !obstacles.contains { frame.intersects($0.insetBy(dx: -6, dy: -6)) }
            // Keep drill-in pages on the same side unless that would hide content.
            let value = frame.height + (clear ? h : 0) + (side == prefer ? 0.5 : 0)
            if value > score { best = (frame, side); score = value }
        }
        if score >= 0 { return best }
        return (clamp(CGRect(origin: mic.origin, size: size), to: area), .above)
    }
}
