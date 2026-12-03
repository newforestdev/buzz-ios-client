@testable import BuzzKit
import Foundation
import NostrCore
import Testing

@Suite("Inaccessible channel cache")
struct ChannelCacheCleanupTests {
    @Test("a complete nonempty directory clears inaccessible history while an empty answer preserves it")
    func inaccessibleHistoryIsPurged() async throws {
        let database = TempDatabase()
        defer { database.remove() }
        let store = try database.open()
        let relay = try Fixture()
        let identity = try Fixture()
        let liveMetadata = try relay.event(.groupMetadata, "", tags: [["d", "live"]], at: 10)
        let liveRoster = try relay.event(.groupMembers, "", tags: [["d", "live"], ["p", identity.pubkey]], at: 11)
        let goneMetadata = try relay.event(.groupMetadata, "", tags: [["d", "gone"]], at: 10)
        let goneRoster = try relay.event(.groupMembers, "", tags: [["d", "gone"], ["p", identity.pubkey]], at: 11)
        let message = try identity.message("cached history", in: "gone", at: 12)
        try await store.ingest(batch: [liveMetadata, liveRoster, goneMetadata, goneRoster, message], phase: .backfill)
        try await store.saveComposerDraft(channel: "gone", root: nil, text: "unsent", tokens: "")
        try await store.markChannelAccess(identity: identity.pubkey, channel: "gone", state: .active)

        // An empty answer cannot erase history or replace the previous access verdict.
        let committed = try await store.applyChannelDirectorySnapshot(
            ChannelDirectorySnapshot(events: [], states: ["gone": .unavailable]), identity: identity.pubkey
        )
        #expect(!committed)
        #expect(try store.channelAccessState(identity: identity.pubkey, channel: "gone") == .active)
        #expect(try store.timeline(channel: "gone").map(\.content) == ["cached history"])

        // A sound response retires the missing channel.
        try await store.applyChannelDirectorySnapshot(
            ChannelDirectorySnapshot(events: [liveMetadata, liveRoster], states: ["live": .active, "gone": .unavailable]),
            identity: identity.pubkey
        )
        #expect(try store.timeline(channel: "gone").isEmpty)
        #expect(try store.composerDraft(channel: "gone", root: nil)?.text == "unsent")
        #expect(try store.channelAccessState(identity: identity.pubkey, channel: "gone") == .unavailable)
        #expect(try await store.strings("SELECT id FROM channel ORDER BY id", column: "id") == ["live"])
        #expect(try await store.strings("SELECT id FROM event WHERE h = 'gone'", column: "id").isEmpty)
        try await store.rebuildProjections()
        #expect(try await store.strings("SELECT id FROM channel ORDER BY id", column: "id") == ["live"])
    }

}
