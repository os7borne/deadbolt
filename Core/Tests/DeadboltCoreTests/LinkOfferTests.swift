import XCTest
@testable import DeadboltCore

final class LinkOfferTests: XCTestCase {
    func testRoundTrip() throws {
        let o = LinkOffer.make()
        XCTAssertEqual(o.room.count, 32)
        XCTAssertEqual(o.secret.count, 32)
        XCTAssertEqual(try LinkOffer(uri: o.uri), o)
    }

    func testTwoOffersDiffer() {
        XCTAssertNotEqual(LinkOffer.make(), LinkOffer.make())
    }

    func testRejectsOtherLinkCodesAndDamage() throws {
        let o = LinkOffer.make()
        // A new device's own QR (an invite) is not an offer.
        let invite = LinkInvite(room: o.room, ephemeral: Data(repeating: 4, count: 65), secret: o.secret)
        XCTAssertThrowsError(try LinkOffer(uri: invite.uri))
        // …and an offer is not an invite.
        XCTAssertThrowsError(try LinkInvite(uri: o.uri))
        XCTAssertThrowsError(try LinkOffer(uri: "https://example.com"))
        XCTAssertThrowsError(try LinkOffer(uri: o.uri.replacingOccurrences(of: "v=1", with: "v=2")))
        XCTAssertThrowsError(try LinkOffer(uri: "deadbolt://offer?v=1&r=zz&s=\(o.secret.base64URL)"))
        XCTAssertThrowsError(try LinkOffer(uri: "deadbolt://offer?v=1&r=\(o.room)&s=AAAA"))
        XCTAssertThrowsError(try LinkOffer(uri: "deadbolt://offer?v=1&r=\(o.room)"))
    }
}

final class LinkChunksTests: XCTestCase {
    private func blob(_ n: Int) -> Data { Data((0..<n).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ 7) }) }

    func testSmallVaultIsOneUnnumberedMessage() throws {
        let m = try LinkChunks.messages(for: blob(1000))
        XCTAssertEqual(m.count, 1)
        XCTAssertNil(m[0].part)
        var a = LinkChunks.Assembler()
        XCTAssertEqual(a.add(m[0]), blob(1000))
    }

    func testBigVaultSplitsAndReassemblesInAnyOrderWithRepeats() throws {
        let data = blob(2_000_000)
        let m = try LinkChunks.messages(for: data)
        XCTAssertEqual(m.count, 4)
        for x in m { XCTAssertLessThan(x.sealed!.count, LinkChunks.pieceSize + 1) }
        var a = LinkChunks.Assembler()
        for i in [2, 0, 2, 3] { XCTAssertNil(a.add(m[i])) }
        XCTAssertEqual(a.add(m[1]), data)
    }

    func testBadPartNumbersAreIgnoredAndHugeVaultsRefused() throws {
        var a = LinkChunks.Assembler()
        XCTAssertNil(a.add(LinkMessage(kind: .vault, sealed: Data([1]), part: 5, parts: 3)))
        XCTAssertNil(a.add(LinkMessage(kind: .vault, sealed: Data([1]), part: -1, parts: 3)))
        XCTAssertNil(a.add(LinkMessage(kind: .vault, sealed: Data([1]), part: 0, parts: 1000)))
        XCTAssertThrowsError(try LinkChunks.messages(for: Data(count: 31 * 10), pieceSize: 10))
    }

    func testMessagesRoundTripThroughJSON() throws {
        let m = try LinkChunks.messages(for: blob(1_300_000))
        let back = try JSONDecoder.relay.decode(LinkMessage.self, from: try JSONEncoder.relay.encode(m[1]))
        XCTAssertEqual(back.part, 1)
        XCTAssertEqual(back.parts, 3)
        // an old message (no part fields) still decodes
        let old = try JSONDecoder.relay.decode(LinkMessage.self, from: try JSONEncoder.relay.encode(LinkMessage(kind: .vault, sealed: Data([9]))))
        XCTAssertNil(old.part)
    }
}
