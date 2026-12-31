import Foundation

// DeviceHub addition. This cache holds only a public model → MIoT type mapping.
// Store the cache timestamp inside the record so restores cannot renew stale data.
struct SpecIndexCache {
    struct Record: Codable {
        let fetched: Date
        let entries: [String: String]
    }
    enum CacheIssue: Error { case emptyResponse }

    let location: URL
    private let lifetime: TimeInterval = 7 * 24 * 60 * 60

    private func load() -> Record? {
        do {
            let meta = try location.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard meta.isRegularFile == true, meta.isSymbolicLink != true,
                  let size = meta.fileSize, (1...32_000_000).contains(size) else { return nil }
            let bytes = try Data(contentsOf: location, options: .mappedIfSafe)
            let record = try PropertyListDecoder().decode(Record.self, from: bytes)
            return record.entries.isEmpty ? nil : record
        } catch {
            return nil
        }
    }

    func resolve(at now: Date = Date(), download: () async throws -> [String: String]) async throws -> [String: String] {
        let stored = load()
        if let stored, (0..<lifetime).contains(now.timeIntervalSince(stored.fetched)) {
            return stored.entries
        }
        let entries: [String: String]
        do {
            entries = try await download()
            guard !entries.isEmpty else { throw CacheIssue.emptyResponse }
        } catch {
            if error is CancellationError { throw error }
            guard let stored else { throw error }
            return stored.entries
        }
        let record = Record(fetched: now, entries: entries)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        if let bytes = try? encoder.encode(record) {
            try? bytes.write(to: location, options: .atomic)
        }
        return entries
    }
}
