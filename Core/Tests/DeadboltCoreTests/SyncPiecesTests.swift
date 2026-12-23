import CryptoKit
import Foundation
import Testing
@testable import DeadboltCore

@Suite struct SyncPiecesTests {
    private func bigVault(_ n: Int, noteBytes: Int = 400) throws -> Vault {
        var v = Vault()
        for i in 0..<n {
            let id = try v.save(host: "site\(i).example.com", username: "user\(i)", password: "pw-\(i)-" + String(repeating: "x", count: 20))
            var item = v.login(id)!
            item.notes = String(repeating: "n", count: noteBytes)
            v.upsert(item)
        }
        v.stamp(changesFrom: Vault(), node: "A", now: Date(timeIntervalSince1970: 1_000))
        return v
    }

    @Test func aVaultThatFitsIsOnePieceUnchanged() throws {
        let v = try bigVault(5)
        let p = try v.syncPieces()
        #expect(p.count == 1)
        #expect(p[0] == v)
    }

    @Test func aBigVaultSplitsIntoBoundedPiecesThatMergeBackToTheOriginal() throws {
        var v = try bigVault(120)
        v.generator = PasswordGenerator.Settings()
        v.accountNumber = "4821093711562204"
        let clock = HLC(millis: 5_000, counter: 0, node: "A")
        v.metaClocks = ["accountNumber": clock, "generator": clock] // vault-level fields only merge with a clock, as in real syncs
        let limit = 6_000
        let pieces = try v.syncPieces(maxBytes: limit)
        #expect(pieces.count > 5)
        for p in pieces { #expect(try JSONEncoder.deadbolt.encode(p).count <= limit + 1_500) } // at most one item over

        // vault-level fields travel once, in the first piece
        #expect(pieces[0].accountNumber == "4821093711562204")
        #expect(pieces.dropFirst().allSatisfy { $0.accountNumber == nil && ($0.devices ?? []).isEmpty })

        var back = Vault()
        for p in pieces { back.merge(p) }
        #expect(back.logins.sorted { $0.id.uuidString < $1.id.uuidString } == v.logins.sorted { $0.id.uuidString < $1.id.uuidString })
        #expect(back.accountNumber == v.accountNumber)
        #expect(back.generator == v.generator)
    }

    @Test func piecesMergeInAnyOrderAndRepeats() throws {
        let v = try bigVault(60)
        let pieces = try v.syncPieces(maxBytes: 5_000)
        #expect(pieces.count > 3)
        var a = Vault(), b = Vault()
        for p in pieces { a.merge(p) }
        for p in pieces.reversed() + pieces { b.merge(p) }
        #expect(a.logins.count == 60)
        #expect(Set(a.logins.map(\.id)) == Set(b.logins.map(\.id)))
        #expect(a.logins.sorted { $0.id.uuidString < $1.id.uuidString } == b.logins.sorted { $0.id.uuidString < $1.id.uuidString })
    }

    @Test func tombstonesAndOtherItemTypesSurviveSplitting() throws {
        var v = try bigVault(40)
        let gone = v.logins[0].id
        v.delete(gone)
        v.upsert(NoteItem(title: "n", body: String(repeating: "b", count: 300)))
        v.upsert(CardItem(title: "Visa", cardholderName: "A B", number: "4111111111111111", expMonth: 12, expYear: 2030, securityCode: "123"))
        let pieces = try v.syncPieces(maxBytes: 4_000)
        var back = Vault()
        for p in pieces { back.merge(p) }
        #expect(back.login(gone) == nil)
        #expect(back.notes.count == 1 && back.cards.count == 1)
        #expect(back.logins.count == 39)
    }

    @Test func anOversizedItemGetsItsOwnPiece() throws {
        var v = try bigVault(3, noteBytes: 10)
        var item = v.logins[0]
        item.notes = String(repeating: "z", count: 30_000)
        v.upsert(item)
        let pieces = try v.syncPieces(maxBytes: 5_000)
        #expect(pieces.contains { $0.logins.contains { $0.id == item.id } })
        var back = Vault(); for p in pieces { back.merge(p) }
        #expect(back.logins.count == 3)
    }

    @Test func eachSealedMessageOpensAndFitsTheRelayLimit() throws {
        // ~2.4 MB of plain JSON: the size that made the relay answer 413
        let v = try bigVault(1_300, noteBytes: 1_500)
        #expect(try JSONEncoder.deadbolt.encode(v).count > 2_000_000)
        let vk = VaultKey.generate(epoch: 1)
        let keys = try DeviceKeys.generate(preferSecureEnclave: false)
        let rec = DeviceRecord(id: "A", name: "A", model: "t", platform: "t", signingKey: try keys.signingPublicKey, agreementKey: try keys.agreementPublicKey)

        let messages = try SyncMessage.makeAll(.snapshot, payload: v, from: "A", keys: keys, vaultKey: vk)
        #expect(messages.count >= 3)
        var back = Vault()
        for m in messages {
            // what the relay checks: the JSON body of one message (relay/src/index.js MAX_BODY = 1_500_000)
            #expect(try JSONEncoder.relay.encode(m).count < 1_500_000)
            back.merge(try m.open(vaultKey: vk, devices: [rec]))
        }
        #expect(back.logins.count == 1_300)
    }

    @Test func aSmallChangeIsStillOneMessage() throws {
        let vk = VaultKey.generate(epoch: 1)
        let keys = try DeviceKeys.generate(preferSecureEnclave: false)
        let v = try bigVault(3)
        #expect(try SyncMessage.makeAll(.delta, payload: v, from: "A", keys: keys, vaultKey: vk).count == 1)
    }
}
