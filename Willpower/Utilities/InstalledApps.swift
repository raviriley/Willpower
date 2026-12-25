import AppKit
import WillpowerKit

nonisolated struct InstalledApp: Identifiable, Hashable, Sendable {
    let app: BlockedApp
    let url: URL
    let isGame: Bool
    var id: String { app.id }
}

nonisolated enum InstalledApps {
    /// Apps in the usual folders, and games that Steam keeps in its own.
    static func all() -> [InstalledApp] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let folders = [
            URL(fileURLWithPath: "/Applications"),
            URL(fileURLWithPath: "/System/Applications"),
            home.appending(path: "Applications"),
            home.appending(path: "Library/Application Support/Steam/steamapps/common")
        ]
        var seen = AppBlocking.protectedApps
        return folders.flatMap { apps(in: $0, depth: 2) }
            .filter { seen.insert($0.id).inserted }
            .sorted { $0.app.name.localizedStandardCompare($1.app.name) == .orderedAscending }
    }

    private static func apps(in folder: URL, depth: Int) -> [InstalledApp] {
        let entries = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)) ?? []
        return entries.flatMap { url -> [InstalledApp] in
            if url.pathExtension == "app" { return app(at: url).map { [$0] } ?? [] }
            let isFolder = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
            return depth > 1 && isFolder ? apps(in: url, depth: depth - 1) : []
        }
    }

    static func app(at url: URL) -> InstalledApp? {
        // iPhone and iPad apps on a Mac sit inside a wrapper.
        guard let bundle = [url, url.appending(path: "WrappedBundle")].lazy.compactMap(Bundle.init(url:)).first(where: { $0.bundleIdentifier != nil }),
              let identifier = bundle.bundleIdentifier else { return nil }
        let category = bundle.object(forInfoDictionaryKey: "LSApplicationCategoryType") as? String ?? ""
        let name = FileManager.default.displayName(atPath: url.path)
        return InstalledApp(
            app: BlockedApp(bundleIdentifier: identifier, name: name.hasSuffix(".app") ? String(name.dropLast(4)) : name),
            url: url,
            isGame: category.contains("games") || url.path.contains("/steamapps/common/") || launchers.contains(identifier)
        )
    }

    /// Game launchers often file themselves under another category, or none.
    private static let launchers: Set<String> = [
        "com.valvesoftware.steam", "com.epicgames.EpicGamesLauncher", "net.battle.app", "com.roblox.RobloxPlayer",
        "com.mojang.minecraftlauncher", "com.nvidia.gfnpc.mall", "com.blizzard.bna", "com.gog.galaxy"
    ]
}
