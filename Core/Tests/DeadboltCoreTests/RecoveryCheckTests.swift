import XCTest
@testable import DeadboltCore

/// Small deterministic generator (SplitMix64) so the picks can be asserted.
private struct Seeded: RandomNumberGenerator {
    var s: UInt64
    mutating func next() -> UInt64 {
        s &+= 0x9E3779B97F4A7C15
        var z = s
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

final class RecoveryCheckTests: XCTestCase {
    func testPicksAreDistinctSortedInRangeAndApart() {
        for seed in 0..<2000 {
            var g = Seeded(s: UInt64(seed))
            let p = RecoveryCheck.indices(count: 24, using: &g)
            XCTAssertEqual(p.count, 3)
            XCTAssertEqual(p, p.sorted())
            XCTAssertTrue(p.allSatisfy { (0..<24).contains($0) })
            XCTAssertGreaterThan(p[1] - p[0], 1)
            XCTAssertGreaterThan(p[2] - p[1], 1)
        }
    }

    func testSameSeedSamePicks() {
        var a = Seeded(s: 42), b = Seeded(s: 42)
        XCTAssertEqual(RecoveryCheck.indices(using: &a), RecoveryCheck.indices(using: &b))
    }

    func testSmallestListStillWorks() {
        var g = Seeded(s: 7)
        XCTAssertEqual(RecoveryCheck.indices(count: 5, using: &g), [0, 2, 4])
    }

    func testMatchingIgnoresCaseAndSpaces() {
        XCTAssertTrue(RecoveryCheck.matches("  Orbit ", expected: "orbit"))
        XCTAssertFalse(RecoveryCheck.matches("orbi", expected: "orbit"))
        XCTAssertFalse(RecoveryCheck.matches("", expected: "orbit"))
    }

    func testWordlistHelpers() {
        XCTAssertTrue(RecoveryCheck.isWord("abandon"))
        XCTAssertTrue(RecoveryCheck.isWord(" ABANDON "))
        XCTAssertFalse(RecoveryCheck.isWord("abandn"))
        XCTAssertTrue(RecoveryCheck.isPrefix("aban"))
        XCTAssertTrue(RecoveryCheck.isPrefix(""))
        XCTAssertFalse(RecoveryCheck.isPrefix("qzx"))
    }
}
