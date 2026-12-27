import Foundation
import ManagedSettings
import ManagedSettingsUI
import UIKit
import WillpowerKit

/// The screen iOS shows over a blocked app or website.
final class ShieldExtension: ShieldConfigurationDataSource {
    override func configuration(shielding application: Application) -> ShieldConfiguration {
        shield(name: application.localizedDisplayName) { selection in
            application.token.map(selection.apps.contains) ?? false
        }
    }

    override func configuration(shielding application: Application, in category: ActivityCategory) -> ShieldConfiguration {
        shield(name: application.localizedDisplayName) { selection in
            category.token.map(selection.categories.contains) ?? false
        }
    }

    override func configuration(shielding webDomain: WebDomain) -> ShieldConfiguration {
        // On an iPhone, the token for www.tiktok.com matched none of the picked ones, so it cannot tell which list has the website.
        shield(name: webDomain.domain) { !$0.websites.isEmpty }
    }

    override func configuration(shielding webDomain: WebDomain, in category: ActivityCategory) -> ShieldConfiguration {
        shield(name: webDomain.domain) { selection in
            category.token.map(selection.categories.contains) ?? false
        }
    }

    private func shield(name: String?, isCovered: (AppSelection) -> Bool) -> ShieldConfiguration {
        ShieldConfiguration(
            backgroundBlurStyle: .systemThickMaterial,
            icon: UIImage(systemName: "shield.fill")?.withTintColor(.accent, renderingMode: .alwaysOriginal),
            title: .init(text: "\(name ?? "This") is blocked", color: .label),
            subtitle: .init(text: reason(isCovered), color: .secondaryLabel),
            primaryButtonLabel: .init(text: "OK", color: .white),
            primaryButtonBackgroundColor: .accent
        )
    }

    private func reason(_ isCovered: (AppSelection) -> Bool) -> String {
        guard let data = try? PhoneStore.load() else { return "Willpower is blocking it." }
        let now = Date().addingTimeInterval(data.state.clockOffset)
        let blocks = data.state.activeBlocks.filter { $0.isRunning(at: now) && data.apps.blocks[$0.id].map(isCovered) == true }
        guard let block = blocks.max(by: { ($0.expiresAt ?? .distantFuture) < ($1.expiresAt ?? .distantFuture) }) else {
            return "Open Willpower to see when it ends."
        }
        let name = data.state.blocklists.first { $0.id == block.blocklistId }?.name ?? "A block"
        guard let end = block.expiresAt else { return "\(name) is on." }
        let time = end.formatted(date: Calendar.current.isDateInToday(end) ? .omitted : .abbreviated, time: .shortened)
        return "\(name) runs until \(time)."
    }
}

private extension UIColor {
    static let accent = UIColor(red: 0.388, green: 0.271, blue: 0.776, alpha: 1)
}
