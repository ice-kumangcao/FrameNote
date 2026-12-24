import Foundation
import FrameCore

/// Session-only cache, keyed by the exact coordinates. Nearby attractions never
/// become a caption unless selected by the user.
@MainActor
final class PlaceLookup {
    typealias Resolver = @MainActor (PhotoCoordinates) async throws -> PlaceResult
    private let resolve: Resolver
    private let timeout: Duration
    private struct Entry {
        let place: PhotoPlace
        let expires: ContinuousClock.Instant
    }
    private var cache: [PhotoCoordinates:Entry] = [:]

    init(timeout: Duration = .seconds(8), resolve: @escaping Resolver = PlaceResult.resolve) {
        self.timeout = timeout
        self.resolve = resolve
    }

    func place(for coordinate: PhotoCoordinates) async -> PhotoPlace? {
        guard !Task.isCancelled else { return nil }
        if let cached = cache[coordinate], cached.expires > .now { return cached.place }
        // Stop waiting even when an underlying system service ignores cancellation.
        let (stream, continuation) = AsyncStream<PhotoPlace>.makeStream()
        let worker = Task { [resolve] in
            defer { continuation.finish() }
            guard !Task.isCancelled, let place = try? await resolve(coordinate).photoPlace,
                  !Task.isCancelled else { return }
            continuation.yield(place)
        }
        let timer = Task { [timeout] in
            try await Task.sleep(for:timeout)
            continuation.finish()
        }
        defer { timer.cancel(); worker.cancel() }
        for await answer in stream {
            guard !Task.isCancelled else { return nil }
            if cache.count >= 128 { cache.removeAll(keepingCapacity:true) }
            // 短暂复用不完整的结果，避免首次只有城市时整次会话都无法重查。
            let duration: Duration = answer.site == nil ? .seconds(30) : .seconds(1800)
            cache[coordinate] = Entry(place:answer,expires:.now.advanced(by:duration))
            return answer
        }
        return nil
    }
}
