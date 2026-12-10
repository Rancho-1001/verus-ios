import Foundation
import Testing

@testable import Verus

/// Zips a folder the way the app does, so the reader is tested against the
/// exact writer it has to survive rather than against a fixture.
private func zipFolder(_ folder: URL) throws -> URL {
    var coordinationError: NSError?
    var result: URL?
    NSFileCoordinator().coordinate(
        readingItemAt: folder, options: [.forUploading], error: &coordinationError
    ) { temporary in
        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent("zip-test-\(UUID().uuidString).zip")
        try? FileManager.default.copyItem(at: temporary, to: destination)
        result = destination
    }
    if let coordinationError { throw coordinationError }
    return try #require(result)
}

private func makeFolder(_ files: [String: Data]) throws -> URL {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("zip-src-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    for (path, data) in files {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try data.write(to: url)
    }
    return root
}

@Suite("Zip reading")
struct ZipReaderTests {

    @Test("what the app writes, the app can read back")
    func roundTrip() throws {
        // The test that matters: the exporter's own output, not a fixture
        // from somewhere else with different conventions.
        let text = String(repeating: "date,pounds,kilograms\n2026-12-10,179.4,81.4\n", count: 200)
        let folder = try makeFolder([
            "README.txt": Data("Verus export".utf8),
            "weigh-ins.csv": Data(text.utf8),
            "photos/one.jpg": Data((0..<4_096).map { UInt8($0 % 251) }),
        ])
        let zip = try zipFolder(folder)
        let entries = try ZipReader.entries(of: zip)

        let byName = Dictionary(uniqueKeysWithValues: entries.map {
            (($0.path as NSString).lastPathComponent, $0.data)
        })
        #expect(byName["README.txt"] == Data("Verus export".utf8))
        // Compressible text, so this one actually exercises the inflater.
        #expect(byName["weigh-ins.csv"] == Data(text.utf8))
        #expect(byName["one.jpg"]?.count == 4_096)
    }

    @Test("a file too random to compress still comes back byte for byte")
    func storedEntry() throws {
        // Incompressible bytes are often stored rather than deflated, which
        // is a different branch of the reader.
        var generator = SystemRandomNumberGenerator()
        let noise = Data((0..<8_192).map { _ in UInt8.random(in: 0...255, using: &generator) })
        let folder = try makeFolder(["noise.bin": noise])
        let entries = try ZipReader.entries(of: try zipFolder(folder))
        #expect(entries.first?.data == noise)
    }

    @Test("an empty file survives the trip")
    func emptyFile() throws {
        let folder = try makeFolder(["empty.txt": Data()])
        let entries = try ZipReader.entries(of: try zipFolder(folder))
        #expect(entries.count == 1)
        #expect(entries.first?.data.isEmpty == true)
    }

    @Test("folders are structure, not entries")
    func directoriesAreSkipped() throws {
        let folder = try makeFolder([
            "a.txt": Data("a".utf8),
            "photos/b.txt": Data("b".utf8),
        ])
        let entries = try ZipReader.entries(of: try zipFolder(folder))
        #expect(entries.count == 2)
        #expect(entries.allSatisfy { !$0.path.hasSuffix("/") })
    }

    @Test("unpacking writes the files and keeps the shape")
    func unpack() throws {
        let folder = try makeFolder([
            "verus-export.json": Data("{}".utf8),
            "photos/one.jpg": Data("image".utf8),
        ])
        let zip = try zipFolder(folder)
        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent("unpacked-\(UUID().uuidString)", isDirectory: true)
        let written = try ZipReader.unpack(zip, into: destination)

        #expect(written.count == 2)
        let json = try #require(written.first { $0.hasSuffix("verus-export.json") })
        let onDisk = destination.appendingPathComponent(json)
        #expect(FileManager.default.fileExists(atPath: onDisk.path))
        #expect(try Data(contentsOf: onDisk) == Data("{}".utf8))
    }

    @Test("something that is not a zip is refused rather than guessed at")
    func notAZip() {
        let nonsense = Data(repeating: 0x41, count: 1_000)
        #expect(throws: ZipReader.ZipError.notAZip) {
            try ZipReader.entries(in: nonsense)
        }
    }

    @Test("an empty file is not a zip either")
    func emptyInput() {
        #expect(throws: ZipReader.ZipError.notAZip) {
            try ZipReader.entries(in: Data())
        }
    }
}
