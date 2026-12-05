import AppKit

enum ApplicationCatalog {
    // Built once on the worker, never from a SwiftUI row's body.
    static func discover() -> [String: AppIdentity] {
        var apps: [String: AppIdentity] = [:]
        let fm = FileManager.default
        let roots = [URL(fileURLWithPath: "/Applications"), fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications"),
                     URL(fileURLWithPath: "/System/Applications")]
        for root in roots {
            guard let iterator = fm.enumerator(at: root, includingPropertiesForKeys: [.isSymbolicLinkKey],
                                               options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            while let url = iterator.nextObject() as? URL {
                guard url.pathExtension == "app", url.standardizedFileURL.path == url.resolvingSymlinksInPath().path,
                      let bundle = Bundle(url: url), let id = bundle.bundleIdentifier else { continue }
                let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                    ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
                    ?? url.deletingPathExtension().lastPathComponent
                if apps[id] == nil { apps[id] = AppIdentity(id: id, name: name, appPath: url.path) }
            }
        }
        return apps
    }
}
