import FamilyControls
import ManagedSettings
import WillpowerKit

/// Apps, categories, and websites picked with Screen Time. The tokens mean nothing on another device.
nonisolated struct AppSelection: DeviceAppSelection {
    var apps: Set<ApplicationToken> = []
    var categories: Set<ActivityCategoryToken> = []
    var websites: Set<WebDomainToken> = []

    init() {}

    init(_ picked: FamilyActivitySelection) {
        apps = picked.applicationTokens
        categories = picked.categoryTokens
        websites = picked.webDomainTokens
    }

    var picked: FamilyActivitySelection {
        var selection = FamilyActivitySelection()
        selection.applicationTokens = apps
        selection.categoryTokens = categories
        selection.webDomainTokens = websites
        return selection
    }

    var hasApps: Bool { !apps.isEmpty || !categories.isEmpty }
    var isEmpty: Bool { !hasApps && websites.isEmpty }

    func union(_ other: AppSelection) -> AppSelection {
        var result = self
        result.apps.formUnion(other.apps)
        result.categories.formUnion(other.categories)
        result.websites.formUnion(other.websites)
        return result
    }

    func subtracting(_ other: AppSelection) -> AppSelection {
        var result = self
        result.apps.subtract(other.apps)
        result.categories.subtract(other.categories)
        result.websites.subtract(other.websites)
        return result
    }

    func covers(_ other: AppSelection) -> Bool {
        apps.isSuperset(of: other.apps) && categories.isSuperset(of: other.categories) && websites.isSuperset(of: other.websites)
    }
}
