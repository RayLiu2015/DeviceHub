import Foundation

@main struct SpecIndexTests {
    enum SampleError: Error { case offline }

    static func main() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("example.plist")
        let cache = SpecIndexCache(location: url)
        let now = Date(timeIntervalSince1970: 10_000_000)
        let weekLater = now.addingTimeInterval(7 * 24 * 60 * 60)
        let sample = ["fixture.light":"urn:example:light"]
        let updated = ["fixture.fan":"urn:example:fan"]
        let first = try await cache.resolve(at: now) { sample }
        precondition(first == sample)
        let cached = try await cache.resolve(at: weekLater.addingTimeInterval(-1)) { fatalError("Unexpected network access") }
        precondition(cached == first)
        let stale = try await cache.resolve(at: weekLater) { throw SampleError.offline }
        precondition(stale == sample)
        let empty = try await cache.resolve(at: weekLater) { [:] }
        precondition(empty == sample)
        do {
            _ = try await cache.resolve(at: weekLater) { throw CancellationError() }
            fatalError("Cancellation converted to success")
        } catch is CancellationError {}
        let fresh = try await cache.resolve(at: weekLater) { updated }
        precondition(fresh == updated)
        let earlier = try await cache.resolve(at: now) { sample }
        precondition(earlier == sample)
        try Data("damaged".utf8).write(to: url)
        do {
            _ = try await cache.resolve(at: now) { throw SampleError.offline }
            fatalError("Corrupt index accepted")
        } catch SampleError.offline {}
        let recovered = try await cache.resolve(at: now) { updated }
        precondition(recovered == updated)
        let linked = directory.appendingPathComponent("example-link")
        try FileManager.default.createSymbolicLink(at: linked, withDestinationURL: url)
        let separate = try await SpecIndexCache(location: linked).resolve(at: now) { sample }
        precondition(separate == sample)
        let original = try await cache.resolve(at: now) { fatalError("Original cache lost") }
        precondition(original == updated)
        print("公开规格索引测试通过 · 有效期、离线、空数据、取消、损坏和链接隔离")
    }
}
