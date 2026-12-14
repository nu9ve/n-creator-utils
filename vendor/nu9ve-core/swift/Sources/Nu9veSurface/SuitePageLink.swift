import Foundation

/// nu9ve-surface-v1 §8 and §12.3, from the app's side: whether the suite page of `controllers/suite.json` sends
/// actions to an app (`suite.app.action` with its name). Such an app connects to the agent even with its own map
/// off or without one: the agent opens it hidden and hands it the action after `welcome`, and an app that never
/// says `hello` would lose it. With no map for the device the agent gives it no page, so it paints nothing and
/// only receives those actions. The app reads it again when `controllers/` changes, by events.
public enum SuitePageLink {
    /// `suite.json` is small; a larger one is not read.
    public static let maxBytes = 1 << 20

    /// `<controllers>/suite.json`, next to the folders of the maps (§6); `controllers` is `SurfaceMaps.folder()`.
    public static func url(controllers folder: URL) -> URL { folder.appendingPathComponent("suite.json") }

    public static func sendsActions(to app: String, suiteJSON data: Data) -> Bool {
        guard data.count <= maxBytes,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let page = root["suitePage"] as? [String: Any], page["enabled"] as? Bool != false,
              let devices = page["devices"] as? [[String: Any]] else { return false }
        return devices.contains { device in
            (device["mappings"] as? [[String: Any]] ?? []).contains { mapping in
                mapping["action"] as? String == "suite.app.action"
                    && (mapping["argument"] as? [String: Any])?["app"] as? String == app
            }
        }
    }

    /// The file at `url`, or false when it is missing, unreadable or too large.
    public static func sendsActions(to app: String, suiteFile url: URL) -> Bool {
        guard let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int, size <= maxBytes,
              let data = try? Data(contentsOf: url) else { return false }
        return sendsActions(to: app, suiteJSON: data)
    }
}
