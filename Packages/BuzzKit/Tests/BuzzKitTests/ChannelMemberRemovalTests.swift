@testable import BuzzKit
import Foundation
import NostrCore
import Testing

@Suite("Removing channel members", .timeLimit(.minutes(1)))
struct ChannelMemberRemovalTests {
    @Test("An admin sends the remove command and awaits the relay")
    func adminRemoval() async throws {
        let database = TempDatabase()
        defer { database.remove() }
        let socket = ScriptedRelay()
        let harness = try EngineHarness(path: database.path, identity: try PrivateKey(), relays: [socket])
        let relay = try Fixture()
        try await harness.store.ingest(batch: [
            relay.event(.groupAdmins, "", tags: [["d", "room"], ["p", harness.selfPubkey, "admin"]])
        ], phase: .backfill)
        try await harness.engine.start()
        try await driveAuth(harness.connection, socket)
        await answerDiscovery(on: socket)
        await waitUntil { await harness.engine.state == .running }

        let target = try PrivateKey().publicKey.hex
        let removal = Task { try await harness.engine.removeChannelMember(channelID: "room", pubkey: target.uppercased()) }
        let command = await awaitPublishedEvent(on: socket)
        #expect(command.kind == .groupRemoveUser)
        #expect(command.tags == [["h", "room"], ["p", target]])
        await socket.enqueue(EngineFrames.ok(command.id, true))
        try await removal.value
        await harness.engine.stop()
    }

    @Test("A non-admin cannot issue a removal")
    func nonAdminRejected() async throws {
        let database = TempDatabase()
        defer { database.remove() }
        let socket = ScriptedRelay()
        let harness = try EngineHarness(path: database.path, identity: try PrivateKey(), relays: [socket])
        try await harness.engine.start()
        try await driveAuth(harness.connection, socket)
        await answerDiscovery(on: socket)
        await waitUntil { await harness.engine.state == .running }
        do {
            try await harness.engine.removeChannelMember(channelID: "room", pubkey: try PrivateKey().publicKey.hex)
            Issue.record("Expected removal to be denied")
        } catch let error as ChannelMemberRemovalError {
            #expect(error == .notAuthorized)
        }
        await harness.engine.stop()
    }
}
