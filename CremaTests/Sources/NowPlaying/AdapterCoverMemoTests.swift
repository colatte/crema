import Testing
@testable import Crema

/// The cover memo changes what a repeated cover costs, never what a line says.
struct AdapterCoverMemoTests {

    /// What each line in turn is answered with, through one memo.
    private func answers(to covers: [String?]) -> [[UInt8]?] {
        var memo = AdapterCoverMemo()
        return covers.map { memo.bytes(for: $0) }
    }

    private func address(_ bytes: [UInt8]) -> UnsafeRawPointer? {
        bytes.withUnsafeBytes { $0.baseAddress }
    }

    @Test func aRepeatedCoverIsTheSameBuffer() throws {
        let covers = answers(to: ["AQID", "AQID"])
        let first = try #require(covers[0])
        let second = try #require(covers[1])
        #expect(first == [1, 2, 3])
        // Equality would also pass over a second decode; the address would not.
        #expect(address(first) == address(second))
    }

    @Test func anotherCoverReplacesTheHeldOne() {
        #expect(answers(to: ["AQID", "BAUG", "AQID"]) == [[1, 2, 3], [4, 5, 6], [1, 2, 3]])
    }

    @Test func aLineWithoutAReadableCoverNeverShowsTheHeldOne() {
        #expect(answers(to: ["AQID", nil, "AQID", "not base64"]) == [[1, 2, 3], nil, [1, 2, 3], nil])
    }
}
