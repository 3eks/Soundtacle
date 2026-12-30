import AppKit

/// The logo on an 18-point grid: a loudspeaker whose sound waves are tentacles.
/// `Assets/AppIcon.icon` uses the same shapes.
enum MenuBarMark {
    static let image: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.set()
            speaker.fill()
            tentacles.stroke()
            return true
        }
        image.isTemplate = true
        return image
    }()

    private static var speaker: NSBezierPath {
        let path = NSBezierPath()
        path.move(to: NSPoint(x: 2.2, y: 6.3))
        path.line(to: NSPoint(x: 3.9, y: 6.3))
        path.line(to: NSPoint(x: 7.1, y: 3.7))
        path.curve(to: NSPoint(x: 8.3, y: 4.3), controlPoint: NSPoint(x: 8.3, y: 2.8))
        path.line(to: NSPoint(x: 8.3, y: 13.7))
        path.curve(to: NSPoint(x: 7.1, y: 14.3), controlPoint: NSPoint(x: 8.3, y: 15.2))
        path.line(to: NSPoint(x: 3.9, y: 11.7))
        path.line(to: NSPoint(x: 2.2, y: 11.7))
        path.curve(to: NSPoint(x: 0.9, y: 10.4), controlPoint: NSPoint(x: 0.9, y: 11.7))
        path.line(to: NSPoint(x: 0.9, y: 7.6))
        path.curve(to: NSPoint(x: 2.2, y: 6.3), controlPoint: NSPoint(x: 0.9, y: 6.3))
        path.close()
        return path
    }

    private static var tentacles: NSBezierPath {
        let path = NSBezierPath()
        path.lineWidth = 1.4
        path.lineCapStyle = .round
        for side in [1.0, -1.0] {
            func point(_ x: Double, _ distance: Double) -> NSPoint { NSPoint(x: x, y: 9 + side * distance) }
            path.move(to: point(8.2, 3.3))
            path.curve(to: point(13.4, 7.2), controlPoint1: point(11.6, 3.3), controlPoint2: point(10.6, 7.2))
            path.move(to: point(8.2, 1.1))
            path.curve(to: point(15.4, 4.2), controlPoint1: point(12.7, 1.1), controlPoint2: point(12.0, 4.2))
        }
        path.move(to: NSPoint(x: 15.9, y: 11))
        path.curve(to: NSPoint(x: 15.9, y: 7), controlPoint1: NSPoint(x: 16.9, y: 9.9), controlPoint2: NSPoint(x: 16.9, y: 8.1))
        return path
    }
}
