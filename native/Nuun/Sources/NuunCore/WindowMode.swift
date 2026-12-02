import CoreGraphics


public enum WindowMode: String, Sendable {
    /// `processing` (flow-runner fase 2c, 2026-12-01): a short horizontal window while a flow run applies, with the
    /// travel, the step, the bar and Detener; nothing else to touch while it runs.
    case compact, selection, full, processing
    public var width: Double { switch self { case .compact: 440; case .selection: 780; case .full: 1180; case .processing: 560 } }
    public var height: Double { switch self { case .compact: 700; case .selection: 820; case .full: 900; case .processing: 220 } }
    public var minWidth: Double { switch self { case .compact: 400; case .selection: 640; case .full: 760; case .processing: 460 } }
    public var minHeight: Double { switch self { case .compact, .selection: 560; case .full: 600; case .processing: 190 } }

    /// Whether applying shrinks the window to `processing`: only a window the person left as a window. Full screen,
    /// a zoomed window or one that fills the screen keep their size and show the large progress.
    public static func entersProcessing(from current: WindowMode, frame: CGRect, visible: CGRect,
                                        fullScreen: Bool, zoomed: Bool) -> Bool {
        guard current == .full, !fullScreen, !zoomed, !visible.isEmpty else { return false }
        return frame.width < visible.width * 0.95 || frame.height < visible.height * 0.95
    }
}

/// Where a window goes when it has no saved frame (U1.5, 2026-11-27).
public enum WindowPlacement {
    /// The compact window: its center at three quarters of the screen's width and a little above its middle, so it
    /// floats beside what the person is doing instead of over it. Always inside `visible`.
    public static func compact(width: Double, height: Double, in visible: CGRect) -> CGRect {
        let width = min(width, visible.width), height = min(height, visible.height)
        let x = visible.minX + visible.width * 0.75 - width / 2
        let y = visible.minY + visible.height * 0.56 - height / 2
        return CGRect(x: min(max(visible.minX, x), visible.maxX - width),
                      y: min(max(visible.minY, y), visible.maxY - height), width: width, height: height)
    }
}
