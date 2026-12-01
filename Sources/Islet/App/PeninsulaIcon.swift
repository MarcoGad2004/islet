import AppKit

/// The Dynamic Peninsula menu bar icon (2.0): the island itself, hanging from the top of an 18 pt square, its top
/// corners flaring into the edge like the notch's. A template image, so it follows the menu bar's colour. Clicked, it
/// breathes out once on a spring, like the island does (`breathe`).
enum PeninsulaIcon {
    /// The island with `swell` (0...1) of its breath: up to 2.5 pt wider and 1.5 pt deeper.
    static func image(swell: CGFloat = 0) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: true) { _ in
            let w = 13 + 2.5 * swell, h = 7 + 1.5 * swell, flare: CGFloat = 1.6
            let top: CGFloat = 4, r = min(h / 2, 3.6)
            let x0 = (18 - w) / 2, x1 = x0 + w
            let p = NSBezierPath()
            p.move(to: NSPoint(x: x0 - flare, y: top))
            p.curve(to: NSPoint(x: x0, y: top + flare), controlPoint1: NSPoint(x: x0 - flare * 0.4, y: top),
                    controlPoint2: NSPoint(x: x0, y: top + flare * 0.4))
            p.line(to: NSPoint(x: x0, y: top + h - r))
            p.curve(to: NSPoint(x: x0 + r, y: top + h), controlPoint1: NSPoint(x: x0, y: top + h - r * 0.45),
                    controlPoint2: NSPoint(x: x0 + r * 0.45, y: top + h))
            p.line(to: NSPoint(x: x1 - r, y: top + h))
            p.curve(to: NSPoint(x: x1, y: top + h - r), controlPoint1: NSPoint(x: x1 - r * 0.45, y: top + h),
                    controlPoint2: NSPoint(x: x1, y: top + h - r * 0.45))
            p.line(to: NSPoint(x: x1, y: top + flare))
            p.curve(to: NSPoint(x: x1 + flare, y: top), controlPoint1: NSPoint(x: x1, y: top + flare * 0.4),
                    controlPoint2: NSPoint(x: x1 + flare * 0.4, y: top))
            p.close()
            NSColor.black.setFill()
            p.fill()
            // The top bar it hangs from: the menu bar's edge.
            NSBezierPath(roundedRect: NSRect(x: 1.5, y: 2.4, width: 15, height: 1.6), xRadius: 0.8, yRadius: 0.8).fill()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Dynamic Peninsula"
        return image
    }

    /// One breath on the Bouncy spring (.40 / .66), drawn as frames: out past its full swell and back.
    @MainActor static func breathe(_ button: NSStatusBarButton?, finished: @escaping @MainActor () -> Void = {}) {
        guard let button, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let response = 0.40, damping = 0.66
        let omega = 2 * Double.pi / response, start = Date()
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { t in
            let done = MainActor.assumeIsolated {
                let s = Date().timeIntervalSince(start)
                // Out to 1 and back to 0: a damped spring's step response, then released.
                let decay = exp(-damping * omega * s)
                let out = s < 0.16 ? s / 0.16 : decay * cos(omega * sqrt(1 - damping * damping) * (s - 0.16))
                button.image = image(swell: max(0, min(1.2, CGFloat(out))))
                if s > 0.9 { button.image = image(); finished() }
                return s > 0.9
            }
            if done { t.invalidate() } // outside the closure: a Timer isn't Sendable
        }
        RunLoop.main.add(timer, forMode: .common)
    }
}
