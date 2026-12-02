import CoreGraphics


public enum WindowMode: String, Sendable {
    /// `processing` (flow-runner fase 2c, 2026-12-01): a 4:3 window while a flow run applies, the skin's travel on
    /// top and the step, the bar and Detener under it. «Detalles» grows it down to `processingDetailsHeight` with
    /// the steps and the log (asked by the user: room for the animation, details by growing, not a mode change).
    case compact, selection, full, processing
    public var width: Double { switch self { case .compact: 440; case .selection: 780; case .full: 1180; case .processing: 480 } }
    public var height: Double { switch self { case .compact: 700; case .selection: 820; case .full: 900; case .processing: 360 } }
    public var minWidth: Double { switch self { case .compact: 400; case .selection: 640; case .full: 760; case .processing: 420 } }
    public var minHeight: Double { switch self { case .compact, .selection: 560; case .full: 600; case .processing: 320 } }
    public static let processingDetailsHeight = 640.0

    /// The `processing` frame with or without its details: the width and the top edge stay, the height changes,
    /// and it stays inside `visible`.
    public static func processingFrame(from frame: CGRect, details: Bool, in visible: CGRect) -> CGRect {
        let height = min(details ? processingDetailsHeight : WindowMode.processing.height, visible.height)
        let top = min(frame.maxY, visible.maxY)
        let y = max(visible.minY, top - height)
        return CGRect(x: frame.minX, y: y, width: frame.width, height: height)
    }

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
