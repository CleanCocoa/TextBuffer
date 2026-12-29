import XCTest
@testable import TextRope

func verifyTreeInvariants(_ rope: TextRope, context: String = "", file: StaticString = #filePath, line: UInt = #line) {
    let prefix = context.isEmpty ? "" : "\(context): "
    for violation in treeInvariantViolations(in: rope) {
        XCTFail("\(prefix)\(violation)", file: file, line: line)
    }
}

// MARK: - Validator predicate coverage (DEF-007)

/// The chunk-size and seam predicates must accept exactly the shapes ADR-012 legalizes
/// and reject everything else — no fuzzy byte tolerances.
final class TreeInvariantValidatorTests: XCTestCase {

    // MARK: Undersized leaves

    func testRejectsUndersizedLeafThatItsNeighborCouldAbsorb() {
        let root = TextRope.Node.inner([
            TextRope.Node.leaf(String(repeating: "a", count: 1000)),
            TextRope.Node.leaf(String(repeating: "b", count: 1024)),
        ])
        XCTAssertFalse(
            chunkSizeViolations(in: root).isEmpty,
            "combined 2024 bytes fit a single conforming chunk; the undersized leaf is not starvation-justified"
        )
    }

    func testRejectsUndersizedLeafWhenRedistributionWindowHoldsABoundary() {
        let root = TextRope.Node.inner([
            TextRope.Node.leaf(String(repeating: "a", count: 1000)),
            TextRope.Node.leaf(String(repeating: "b", count: 2048)),
        ])
        XCTAssertFalse(
            chunkSizeViolations(in: root).isEmpty,
            "the combined 3048-byte slice has a Character boundary at every offset of its [1024, 2024] window; redistribution would conform"
        )
    }

    func testAcceptsStarvedShapeFromManifestationThree() {
        // DEF-001 manifestation 3 leaves [1023, 1026]: the combined 2049-byte slice has no
        // Character boundary in its [1024, 1025] window (the emoji spans bytes [1023, 1027)),
        // so the undersized leaf is starvation-justified per ADR-012.
        let part2 = String(repeating: "c", count: 1022) + "\u{1F600}" + String(repeating: "d", count: 1022)
        var rope = TextRope(String(repeating: "a", count: 2048) + String(repeating: "b", count: 2048) + part2)

        rope.delete(in: 1000..<5095)

        let leafSizes = collectLeaves(rope.root).map { $0.chunk.utf8.count }
        XCTAssertEqual(leafSizes, [1023, 1026], "repro precondition changed; the starved shape no longer reproduces")
        XCTAssertEqual(chunkSizeViolations(in: rope.root), [], "the starved [1023, 1026] shape is legal under ADR-012")
        verifyTreeInvariants(rope, context: "manifestation 3 starved shape")
    }

    // MARK: Oversized leaves

    func testAcceptsOversizedLeafHoldingASingleGraphemeCluster() {
        let cluster = "e" + String(repeating: "\u{0301}", count: 1200)
        XCTAssertEqual(cluster.count, 1, "the fixture must be a single grapheme cluster")
        XCTAssertGreaterThan(cluster.utf8.count, TextRope.Node.maxChunkUTF8)
        let root = TextRope.Node.inner([
            TextRope.Node.leaf(String(repeating: "a", count: 1024)),
            TextRope.Node.leaf(cluster),
        ])
        XCTAssertEqual(chunkSizeViolations(in: root), [], "a whole-cluster leaf may exceed maxChunkUTF8")
    }

    func testRejectsOversizedLeafSpanningMultipleCharacters() {
        let root = TextRope.Node.inner([
            TextRope.Node.leaf(String(repeating: "a", count: 2049)),
            TextRope.Node.leaf(String(repeating: "b", count: 1024)),
        ])
        XCTAssertFalse(
            chunkSizeViolations(in: root).isEmpty,
            "a leaf above maxChunkUTF8 holding more than one Character is illegal unconditionally"
        )
    }

    // MARK: Seams

    func testRejectsChunkSeamInsideAGraphemeCluster() {
        // "e" + combining acute forms one Character across the seam: the seam offset is a
        // Unicode scalar boundary but not a Character boundary.
        let root = TextRope.Node.inner([
            TextRope.Node.leaf(String(repeating: "a", count: 1023) + "e"),
            TextRope.Node.leaf("\u{0301}" + String(repeating: "b", count: 1023)),
        ])
        XCTAssertFalse(
            leafSeamViolations(in: root).isEmpty,
            "a seam between a base character and its combining mark falls inside a grapheme cluster"
        )
    }

    func testAcceptsChunkSeamsOnCharacterBoundaries() {
        let root = TextRope.Node.inner([
            TextRope.Node.leaf(String(repeating: "a", count: 1024)),
            TextRope.Node.leaf("\u{1F600}" + String(repeating: "b", count: 1020)),
        ])
        XCTAssertEqual(leafSeamViolations(in: root), [])
    }
}
