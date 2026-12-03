@testable import BuzzKit
import Foundation
import NostrCore
import Testing

@Suite("Relay schedule message visibility")
struct RelayScheduleVisibilityTests {
    @Test("scheduled messages do not appear in chat, previews, unread counts, search or activity")
    func scheduledMessagesAreHidden() async throws {
        let database = TempDatabase()
        defer { database.remove() }
        let store = try database.open()
        let relay = try Fixture()
        let reader = try Fixture()
        let person = try Fixture()
        let metadata = try relay.event(.groupMetadata, "", tags: [["d", "room"], ["name", "Room"]], at: 10)
        let roster = try relay.event(.groupMembers, "", tags: [["d", "room"], ["p", reader.pubkey]], at: 11)
        let ordinary = try person.message("ordinary needle", in: "room", at: 12)
        let scheduled = try relay.event(.channelMessage, "scheduled needle", tags: [["h", "room"], ["p", reader.pubkey]], at: 13)
        let notice = try relay.event(.systemMessage, #"{"type":"member_left","actor":"a"}"#, tags: [["h", "room"]], at: 14)
        try await store.ingest(batch: [metadata, roster, ordinary, scheduled, notice], phase: .backfill)
        try await store.markChannelAccess(identity: reader.pubkey, channel: "room", state: .active)
        // The relay's private key is unavailable to the test; alter only the already
        // verified rows to exercise the read-time author filter.
        try await store.executeForTest("UPDATE event SET pubkey = '\(RelayScheduleMessages.author)' WHERE id IN ('\(scheduled.id)', '\(notice.id)')")

        let rows = try store.timeline(channel: "room", selfPubkey: reader.pubkey)
        #expect(rows.contains { $0.id == ordinary.id })
        #expect(rows.contains { $0.id == notice.id })
        #expect(!rows.contains { $0.id == scheduled.id })
        let channel = try #require(try store.channelList(selfPubkey: reader.pubkey).first)
        #expect(channel.lastMessageID == ordinary.id)
        #expect(channel.unreadCount == 1)
        #expect(channel.unreadMentionCount == 0)
        #expect(try store.searchMessages(query: "needle").map(\.id) == [ordinary.id])
        #expect(try store.searchMessages(query: "needle", channelID: "room").map(\.id) == [ordinary.id])
        #expect(try store.channelNotificationEntries(selfPubkey: reader.pubkey, ids: [scheduled.id]).isEmpty)
        #expect(try store.activityFeed(selfPubkey: reader.pubkey, limit: 20).isEmpty)
    }
}
