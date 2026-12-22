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
