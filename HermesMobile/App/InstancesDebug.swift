#if DEBUG
import Foundation
import HermesKit

/// Two made-up Macs in place of the paired ones, for pictures of the screens that
/// deal with several Macs (the thread list's sections, the Macs list in System,
/// the switcher in the toolbar). Nothing here is the owner's, and with these on
/// nothing is loaded from or saved to the Keychain and no Mac is contacted.
///
/// On with `-debugInstances sample`, or in any launch whose route has `instances`
/// in it (`-debugTab threads -debugRoute sample/instances`,
/// `-debugTab system -debugRoute sample/instances`):
///
///     Studio    active, connected, Hermes 0.23.5
///     MacBook   offline (its section in Threads says so; it has no threads to show)
///
/// `-debugInstances sample-online` has both Macs connected, so the thread list
/// shows a section of threads for each. `-debugInstances sample-twins` names both
/// "Mac", to see them told apart by address.
nonisolated enum DebugInstances {
    static let studioID = UUID(uuidString: "5A3E0C1D-0000-4000-8000-000000000001") ?? UUID()
    static let laptopID = UUID(uuidString: "5A3E0C1D-0000-4000-8000-000000000002") ?? UUID()

    private static var argument: String? { DebugLaunchOptions.instances }

    static var isOn: Bool {
        argument?.hasPrefix("sample") == true || DebugLaunchOptions.routeParts.contains("instances")
    }

    /// Both Macs connected (`-debugInstances sample-online`).
    static var bothOnline: Bool { argument == "sample-online" }

    @MainActor static func makeInstances() -> [HermesInstance] {
        let twins = argument == "sample-twins"
        let studio = HermesConnection(
            id: studioID, name: twins ? "Mac" : "Studio", baseURLs: [URL(string: "http://100.64.0.10:9797")!], token: "")
        let laptop = HermesConnection(
            id: laptopID, name: twins ? "Mac" : "MacBook", baseURLs: [URL(string: "http://100.88.3.17:9797")!], token: "")
        let studioProfiles: [BotProfile] = [
            BotProfile(
                name: "default", isDefault: true, model: "hermes-4-70b", description: "Primary orchestrator",
                displayName: "Orchestrator", uiMeta: ["hermes-bots": ["color": "blue", "shape": "orb:30"]]),
            BotProfile(
                name: "finance", isDefault: false, model: "claude-sonnet-4-5", description: "Invoices & ledger",
                displayName: "Finance Agent", uiMeta: ["hermes-bots": ["color": "green", "shape": "orb:114"]]),
        ]
        let laptopProfiles: [BotProfile] = [
            BotProfile(
                name: "default", isDefault: true, model: "hermes-4-70b", description: "Field & travel agent",
                displayName: "MacBook Hermes", uiMeta: ["hermes-bots": ["color": "cyan", "shape": "orb:52"]]),
        ]
        return [
            HermesInstance(sample: studio, status: .connected, version: "0.23.6", profiles: studioProfiles),
            HermesInstance(
                sample: laptop,
                status: bothOnline ? .connected : .offline(reason: "Can’t reach MacBook. Check that Tailscale is on and the Mac is awake."),
                version: "0.23.6", profiles: laptopProfiles),
        ]
    }
}
#endif
