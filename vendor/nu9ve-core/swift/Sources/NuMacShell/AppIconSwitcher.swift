#if os(macOS)
import AppKit
import Nu9veTheme

/// nu9ve-icon-v1 §6: shows the chosen icon in the Dock and the app switcher while the app runs.
///
/// The bundle always carries the Bender icon (`CFBundleIconFile`), so Finder, Launchpad and the Dock
/// with the app closed show that one. Nothing here touches the bundle: writing a custom icon into it
/// would break the code signature.
@MainActor
public enum AppIconSwitcher {
    /// Applies `style`. `original` is the app's original icon, usually `NSImage(named: "AppIconOriginal")`
    /// from the `AppIcon.icns` of `brand/icons/<app>/original` copied into its resources. With `bender`, or
    /// when the image is missing, the app returns to its bundle icon.
    public static func apply(_ style: AppIconStyle, original: @autoclosure () -> NSImage?) {
        let image = style == .original ? original() : nil
        // nil restores the icon of the bundle.
        NSApplication.shared.applicationIconImage = image
    }
}
#endif
