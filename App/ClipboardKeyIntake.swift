import Foundation
import Combine
import UIKit
import EntrixyCore

@MainActor protocol KeyClipboardReading: AnyObject {
    var changeCount:Int { get }
    var isActive:Bool { get }
    func containsURL() async -> Bool
    func readString() -> String?
}

@MainActor final class SystemKeyClipboard: KeyClipboardReading {
    var changeCount:Int { UIPasteboard.general.changeCount }
    var isActive:Bool { UIApplication.shared.applicationState == .active }
    func containsURL() async -> Bool {
        await withCheckedContinuation { continuation in
            UIPasteboard.general.detectPatterns(for:[.probableWebURL]) { result in
                continuation.resume(returning:(try? result.get().contains(.probableWebURL)) == true)
            }
        }
    }
    func readString() -> String? { UIPasteboard.general.string }
}

/// The website/install handoff prepares the SAME import screen as a link.
/// Reading may require the user's system paste permission; binding still needs
/// the existing explicit acceptance. Never read while locked or in background.
@MainActor final class ClipboardKeyIntake: ObservableObject {
    private let reader:any KeyClipboardReading
    private let defaults:UserDefaults
    private var checking = false
    private var lastChange:Int?
    private var pending:(stamp:Int,value:String)?
    private var offered = Set<String>()
    private static let historyKey = "entrixy.clipboard.processed-key-tags"
    init(reader:(any KeyClipboardReading)? = nil,defaults:UserDefaults = .standard) {
        self.reader = reader ?? SystemKeyClipboard(); self.defaults = defaults
    }
    static func tag(_ invite:GuestInvite) -> String {
        GuestCrypto.hash(Data(("entrixy-clipboard|" + invite.id).utf8))
    }
    static func ignore(_ invite:GuestInvite,defaults:UserDefaults = .standard) {
        ignoreID(invite.id,defaults:defaults)
    }
    static func ignoreID(_ id:String,defaults:UserDefaults = .standard) {
        let fingerprint = GuestCrypto.hash(Data(("entrixy-clipboard|" + id).utf8))
        var tags = defaults.stringArray(forKey:historyKey) ?? []
        tags.removeAll { $0 == fingerprint }; tags.append(fingerprint)
        defaults.set(Array(tags.suffix(2048)),forKey:historyKey)
    }
    private func ready(_ app:AppModel) -> Bool {
        reader.isActive && app.canManageGuestAccess && !app.busy && !app.ownerBusy && !app.hasTaskDialog && app.errorMessage == nil
    }
    func detect(in app:AppModel) async -> String? {
        guard ready(app),!checking else { return nil }
        let stamp = reader.changeCount
        guard stamp != lastChange || pending?.stamp == stamp else { return nil }
        checking = true
        defer { checking = false }
        let raw:String
        if let saved = pending,saved.stamp == stamp { raw = saved.value; pending = nil }
        else {
            pending = nil
            // Metadata detection does not read clipboard contents or trigger
            // the paste prompt for arbitrary notes/passwords in another app.
            guard await reader.containsURL() else { lastChange = stamp; return nil }
            guard ready(app),reader.changeCount == stamp else { return nil }
            lastChange = stamp
            guard let value = reader.readString(),reader.changeCount == stamp,value.utf8.count <= 8192 else { return nil }
            guard ready(app) else { pending = (stamp,value); return nil }
            raw = value
        }
        let text = raw.trimmingCharacters(in:.whitespacesAndNewlines)
        let normalized:String
        if let company = try? CompanyInvite.parse(text) {
            guard !app.companies.contains(where:{ $0.server == company.server && $0.pendingCode == company.code }) else { return nil }
            normalized = text
        } else if let value = try? AccessLink.incomingText(text) { normalized = value }
        else { return nil }
        if let invite = try? GuestInvite.parse(normalized) {
            let fingerprint = Self.tag(invite)
            guard !(defaults.stringArray(forKey:Self.historyKey) ?? []).contains(fingerprint),
                  !app.guests.contains(where:{ $0.id == invite.id }),
                  !app.androidPendingGuests.contains(where:{ $0.id == invite.id }) else { return nil }
            for owner in app.owners where owner.server == invite.server {
                for key in owner.issuedKeys ?? [] {
                    // A broken local owner secret is never a reason to import
                    // a possibly owned key as a new guest automatically.
                    guard let pair = try? key.secrets(masterKey:owner.masterKey) else { return nil }
                    if pair.userKey == invite.userKey { Self.ignore(invite,defaults:defaults); return nil }
                }
            }
        }
        if let link = try? DelegationLink.parse(normalized) {
            guard !app.delegations.contains(where:{ $0.id == link.id }),
                  !app.receivedDelegations.contains(where:{ $0.id == link.id }),
                  !app.passedAccess.contains(where:{ $0.link?.id == link.id }) else { return nil }
        }
        let fingerprint = GuestCrypto.hash(Data(normalized.utf8))
        guard offered.insert(fingerprint).inserted else { return nil }
        return normalized
    }
}
