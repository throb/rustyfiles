import AppKit

extension NSScrollView {
    @MainActor func applyBrowserBars(vertical: Bool = true, horizontal: Bool = false) {
        let enabled = AppSettings.showScrollBars
        scrollerStyle = AppSettings.alwaysShowBars ? .legacy : .overlay
        autohidesScrollers = true
        hasVerticalScroller = enabled && vertical
        hasHorizontalScroller = enabled && horizontal
    }
}

/// Keep the originating pane even when the pen crosses a divider. Only a
/// stationary tap is delivered to the existing middle-click handlers.
@MainActor
final class PenScroll {
    static let shared = PenScroll()
    private var monitor: Any?
    private var down: NSEvent?
    private weak var vertical: NSScrollView?
    private weak var horizontal: NSScrollView?
    private var timer: Timer?
    private var last = 0.0
    private var moved = false

    func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.otherMouseDown, .otherMouseDragged, .otherMouseUp]) { event in
            MainActor.assumeIsolated { PenScroll.shared.handle(event) }
        }
    }

    private func handle(_ event: NSEvent) -> NSEvent? {
        guard event.buttonNumber == 2 else { return event }
        if event.type == .otherMouseDown {
            reset()
            guard AppSettings.penScroll, let window = event.window,
                  let root = window.contentView, let hit = root.hitTest(root.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow),
                  let pane = (hit as? NSScrollView) ?? hit.enclosingScrollView else { return event }
            let strip: NSScrollView
            if let outer = pane.superview?.enclosingScrollView, outer.identifier?.rawValue == "folder-path-scroll" {
                strip = outer
            } else {
                strip = pane
            }
            guard pane.documentVisibleRect.height < (pane.documentView?.bounds.height ?? 0)
                    || strip.documentVisibleRect.width < (strip.documentView?.bounds.width ?? 0) else { return event }
            vertical = pane
            horizontal = strip
            down = event
            last = ProcessInfo.processInfo.systemUptime
            let t = Timer(timeInterval: 1.0/60, repeats: true) { _ in
                MainActor.assumeIsolated { PenScroll.shared.tick() }
            }
            timer = t
            RunLoop.main.add(t, forMode: .common)
            return nil
        }
        guard let press = down else { return event }
        let p = event.locationInWindow
        moved = moved || abs(p.x-press.locationInWindow.x) > 6 || abs(p.y-press.locationInWindow.y) > 6
        if event.type == .otherMouseUp {
            let tap = !moved && event.window === press.window
            reset()
            if tap, let window = press.window {
                window.sendEvent(press)
                window.sendEvent(event)
            }
        }
        return nil
    }

    private func reset() {
        timer?.invalidate()
        timer = nil
        down = nil
        moved = false
    }

    static func step(_ delta: CGFloat, elapsed: Double) -> CGFloat {
        let distance = min(320, max(0, abs(delta)-6))
        return (delta < 0 ? -1 : 1) * distance * (3+distance*0.04) * min(0.05,elapsed)
    }

    private func tick() {
        guard AppSettings.penScroll, NSApp.isActive, let press = down, let window = press.window,
              let vertical, let horizontal, vertical.window === window,
              NSEvent.pressedMouseButtons & 4 != 0 else { reset(); return }
        let p = window.mouseLocationOutsideOfEventStream
        let now = ProcessInfo.processInfo.systemUptime
        let elapsed = min(0.05, now-last)
        last = now
        let dx = Self.step(p.x-press.locationInWindow.x, elapsed: elapsed)
        let dy = Self.step(press.locationInWindow.y-p.y, elapsed: elapsed)
        if dx != 0 || dy != 0 { moved = true }
        if dy != 0 {
            let clip = vertical.contentView
            var origin = clip.bounds.origin
            origin.y += clip.isFlipped ? dy : -dy
            clip.scroll(to: origin)
            vertical.reflectScrolledClipView(clip)
        }
        if dx != 0 {
            let clip = horizontal.contentView
            var origin = clip.bounds.origin
            origin.x += dx
            clip.scroll(to: origin)
            horizontal.reflectScrolledClipView(clip)
        }
    }
}
