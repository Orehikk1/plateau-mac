import Foundation

/// Finds the vendor assets that ship with the app.
///
/// This exists because `Bundle.module` could not be relied on. SwiftPM's
/// generated accessor probes a list of candidate locations, and that list
/// includes the build directory recorded at compile time — which for this
/// project sits under the user's Desktop. A signed app has no standing right
/// to read there, and the probe does not fail cleanly: `_CFBundleCreate` goes
/// into `opendir` and stays there. The app then runs with no reference curves,
/// no battery photo and no replay data, reporting only "No device".
///
/// So resolution is explicit and ordered, cheapest and most certain first.
/// Nothing here probes a path outside the app bundle.
enum AppResources {

    static func url(_ name: String, _ ext: String) -> URL? {
        for candidate in candidates(name, ext) where FileManager.default.fileExists(atPath: candidate.path) {
            return candidate
        }
        return nil
    }

    static func data(_ name: String, _ ext: String) -> Data? {
        url(name, ext).flatMap { try? Data(contentsOf: $0) }
    }

    /// Reads a text resource. Vendor files are Latin-1; ours are UTF-8.
    static func text(_ name: String, _ ext: String, encoding: String.Encoding = .utf8) -> String? {
        guard let data = data(name, ext) else { return nil }
        return String(data: data, encoding: encoding) ?? String(data: data, encoding: .isoLatin1)
    }

    private static func candidates(_ name: String, _ ext: String) -> [URL] {
        var out: [URL] = []
        let file = "\(name).\(ext)"

        // Inside the app bundle: flat in Resources, then in the SwiftPM
        // resource bundle that build_app.sh copies there.
        if let resources = Bundle.main.resourceURL {
            out.append(resources.appendingPathComponent(file))
            out.append(resources
                .appendingPathComponent("SLSSMac_SLSSMac.bundle")
                .appendingPathComponent(file))
        }

        // Beside the executable, which is where `swift build` leaves them.
        let exeDir = Bundle.main.bundleURL.deletingLastPathComponent()
        out.append(exeDir.appendingPathComponent("SLSSMac_SLSSMac.bundle").appendingPathComponent(file))
        out.append(exeDir.appendingPathComponent(file))

        return out
    }
}
