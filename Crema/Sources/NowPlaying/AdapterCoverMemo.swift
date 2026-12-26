import Foundation

/// The last cover the adapter sent, encoded and decoded. A play/pause or a seek
/// repeats the whole cover (~100–500 KB of base64) on its line, and answering
/// the repeat with the same array saves the decode and hands everything above
/// one buffer, which `NowPlaying`'s equality then settles without reading it.
///
/// Keyed on the encoded text and never on the track: a cover can arrive after
/// its title, or be replaced under the same one. One entry, dropped by a line
/// with no cover, so what is held is at most the cover on screen.
struct AdapterCoverMemo {
    private var last: (encoded: String, bytes: [UInt8])?

    /// The decoded cover, or nil when the line has none or it is not base64.
    mutating func bytes(for encoded: String?) -> [UInt8]? {
        if let last, last.encoded == encoded { return last.bytes }
        last = encoded.flatMap { text in
            Data(base64Encoded: text).map { (text, Array($0)) }
        }
        return last?.bytes
    }
}
