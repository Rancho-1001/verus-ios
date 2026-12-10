import Compression
import Foundation

/// Just enough of the zip format to read an export back in.
///
/// iOS ships an archiver — `NSFileCoordinator` with `.forUploading` writes
/// the zip this app exports — and ships nothing at all to read one. The
/// alternatives were to make the user unzip by hand before importing, which
/// is friction at the exact moment somebody is anxious about lost data, or
/// to take a dependency on a zip library for the one feature that must still
/// work in five years. So: about a hundred and fifty lines of the spec.
///
/// Read-only, and deliberately narrow. No encryption, no zip64, no spanned
/// archives. Sizes are taken from the **central directory** rather than the
/// local headers, which is what makes streamed archives readable — a writer
/// that does not know a file's compressed size in advance writes zero in the
/// local header and the truth in a trailing descriptor, and the central
/// directory is the one place both agree.
enum ZipReader {

    struct Entry: Equatable {
        let path: String
        let data: Data
    }

    enum ZipError: LocalizedError, Equatable {
        case notAZip
        case unsupported(String)
        case damaged(String)

        var errorDescription: String? {
            switch self {
            case .notAZip: "That file is not a zip archive."
            case .unsupported(let what): "This archive uses \(what), which Verus cannot read."
            case .damaged(let detail): "The archive is damaged: \(detail)."
            }
        }
    }

    // MARK: - Reading

    static func entries(of url: URL) throws -> [Entry] {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        return try entries(in: data)
    }

    static func entries(in data: Data) throws -> [Entry] {
        let directory = try centralDirectory(in: data)
        return try directory.compactMap { record in
            // Directories are entries with a trailing slash and no content.
            guard !record.name.hasSuffix("/") else { return nil }
            let body = try body(of: record, in: data)
            return Entry(path: record.name, data: body)
        }
    }

    /// Unpacks into `directory`, creating folders as needed, and returns the
    /// paths written.
    ///
    /// Paths are checked before anything is written: an archive from
    /// elsewhere can name `../../somewhere` and walk out of the folder it
    /// was given. That is the oldest trick there is against an unzipper and
    /// it costs two lines to refuse.
    @discardableResult
    static func unpack(_ url: URL, into directory: URL) throws -> [String] {
        let manager = FileManager.default
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        let root = directory.standardizedFileURL.path

        var written: [String] = []
        for entry in try entries(of: url) {
            let destination = directory.appendingPathComponent(entry.path).standardizedFileURL
            guard destination.path.hasPrefix(root) else {
                throw ZipError.damaged("an entry pointed outside the folder")
            }
            try manager.createDirectory(
                at: destination.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try entry.data.write(to: destination)
            written.append(entry.path)
        }
        return written
    }

    // MARK: - The format

    private struct Record {
        let name: String
        let method: UInt16
        let compressedSize: Int
        let uncompressedSize: Int
        let localHeaderOffset: Int
    }

    private static let endOfDirectorySignature: UInt32 = 0x0605_4b50
    private static let directoryEntrySignature: UInt32 = 0x0201_4b50
    private static let localHeaderSignature: UInt32 = 0x0403_4b50

    private static func centralDirectory(in data: Data) throws -> [Record] {
        // The end record sits at the very back, after a comment of up to
        // 64 KB, so it is found by scanning backwards rather than by maths.
        let maximumComment = 65_535 + 22
        let searchStart = max(0, data.count - maximumComment)
        var end: Int?
        var index = data.count - 22
        while index >= searchStart {
            if read32(data, index) == endOfDirectorySignature { end = index; break }
            index -= 1
        }
        guard let end else { throw ZipError.notAZip }

        let count = Int(read16(data, end + 10))
        let directoryOffset = Int(read32(data, end + 16))
        guard directoryOffset < data.count else { throw ZipError.damaged("bad directory offset") }
        if directoryOffset == Int(UInt32.max) { throw ZipError.unsupported("zip64") }

        var records: [Record] = []
        var cursor = directoryOffset
        for _ in 0..<count {
            guard cursor + 46 <= data.count,
                  read32(data, cursor) == directoryEntrySignature
            else { throw ZipError.damaged("truncated directory") }

            let method = read16(data, cursor + 10)
            let compressed = Int(read32(data, cursor + 20))
            let uncompressed = Int(read32(data, cursor + 24))
            let nameLength = Int(read16(data, cursor + 28))
            let extraLength = Int(read16(data, cursor + 30))
            let commentLength = Int(read16(data, cursor + 32))
            let localOffset = Int(read32(data, cursor + 42))

            guard cursor + 46 + nameLength <= data.count else {
                throw ZipError.damaged("truncated entry name")
            }
            let nameBytes = data.subdata(in: (cursor + 46)..<(cursor + 46 + nameLength))
            let name = String(decoding: nameBytes, as: UTF8.self)

            records.append(
                Record(
                    name: name, method: method,
                    compressedSize: compressed, uncompressedSize: uncompressed,
                    localHeaderOffset: localOffset
                )
            )
            cursor += 46 + nameLength + extraLength + commentLength
        }
        return records
    }

    private static func body(of record: Record, in data: Data) throws -> Data {
        let start = record.localHeaderOffset
        guard start + 30 <= data.count, read32(data, start) == localHeaderSignature else {
            throw ZipError.damaged("missing local header for \(record.name)")
        }
        // Only the name and extra lengths are trusted from here; the sizes
        // in a local header can be zero when the writer streamed the file.
        let nameLength = Int(read16(data, start + 26))
        let extraLength = Int(read16(data, start + 28))
        let begin = start + 30 + nameLength + extraLength
        let finish = begin + record.compressedSize
        guard finish <= data.count else { throw ZipError.damaged("truncated \(record.name)") }

        let payload = data.subdata(in: begin..<finish)
        switch record.method {
        case 0:
            return payload
        case 8:
            return try inflate(payload, expecting: record.uncompressedSize, name: record.name)
        default:
            throw ZipError.unsupported("compression method \(record.method)")
        }
    }

    /// Raw DEFLATE, which is what `COMPRESSION_ZLIB` means in Apple's
    /// framework — no zlib wrapper, which is exactly what a zip holds.
    private static func inflate(_ data: Data, expecting size: Int, name: String) throws -> Data {
        guard size > 0 else { return Data() }
        var result = Data(count: size)
        let written: Int = result.withUnsafeMutableBytes { destination in
            data.withUnsafeBytes { source in
                guard let out = destination.bindMemory(to: UInt8.self).baseAddress,
                      let input = source.bindMemory(to: UInt8.self).baseAddress
                else { return 0 }
                return compression_decode_buffer(
                    out, size, input, data.count, nil, COMPRESSION_ZLIB
                )
            }
        }
        guard written == size else {
            throw ZipError.damaged("\(name) did not decompress to its stated size")
        }
        return result
    }

    // MARK: - Little-endian reads

    private static func read16(_ data: Data, _ offset: Int) -> UInt16 {
        guard offset >= 0, offset + 2 <= data.count else { return 0 }
        return UInt16(data[data.startIndex + offset])
            | UInt16(data[data.startIndex + offset + 1]) << 8
    }

    private static func read32(_ data: Data, _ offset: Int) -> UInt32 {
        guard offset >= 0, offset + 4 <= data.count else { return 0 }
        return UInt32(data[data.startIndex + offset])
            | UInt32(data[data.startIndex + offset + 1]) << 8
            | UInt32(data[data.startIndex + offset + 2]) << 16
            | UInt32(data[data.startIndex + offset + 3]) << 24
    }
}
