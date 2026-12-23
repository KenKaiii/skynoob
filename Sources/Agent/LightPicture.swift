import CoreGraphics
import Foundation
import Synchronization
#if canImport(libwebp)
import libwebp
#endif

/// The screenshot as WebP: about half the bytes of the JPEG and as sharp. macOS reads WebP and cannot write it.
/// It goes to the writer alone, whose service takes it, and whatever goes wrong with it the JPEG is what is sent.
final class LightPicture: Sendable {
    private let refused = Mutex(false)

    /// Asks with the lighter picture and, when the service turns that request down before it has said anything, once more with the JPEG (`nil`).
    /// If the JPEG is what it takes, the JPEG is sent from then on.
    func ask(_ light: Task<Data?, Never>?, each: @escaping @Sendable (Step) async -> Void,
             send: (Data?, @escaping @Sendable (Step) async -> Void) async throws -> Void) async throws {
        guard !refused.withLock({ $0 }), let picture = await light?.value else { return try await send(nil, each) }
        let begun = Mutex(false)
        do {
            try await send(picture) { step in
                begun.withLock { $0 = true }
                await each(step)
            }
        } catch let issue as Issue where issue.message == GPTBrain.turnedDown && !begun.withLock({ $0 }) {
            try await send(nil, each)
            refused.withLock { $0 = true }
        }
    }

    /// Made off to the side while the look is still being put together, so nothing that takes the JPEG waits for it.
    static func start(_ image: CGImage, quality: Double) -> Task<Data?, Never> {
        Task.detached(priority: .userInitiated) { webp(image, quality: quality) }
    }

    /// `quality` is the JPEG's own scale, 0 to 1. Nil when it cannot be made.
    static func webp(_ image: CGImage, quality: Double) -> Data? {
        #if canImport(libwebp)
        // WebP carries no colour profile here, so the colours are written as sRGB, which is what a file without one means.
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let canvas = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                     bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
              let pixels = canvas.data else { return nil }
        canvas.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        var config = WebPConfig(), picture = WebPPicture(), result = WebPMemoryWriter()
        guard WebPConfigInit(&config) != 0, WebPPictureInit(&picture) != 0 else { return nil }
        // Ten more on WebP's scale is at least as sharp as the JPEG; method 2 is where a longer search stops paying for itself on the way up.
        config.quality = Float(min(max(quality * 100 + 10, 0), 100)); config.method = 2
        picture.width = Int32(image.width); picture.height = Int32(image.height)
        WebPMemoryWriterInit(&result)
        defer { WebPPictureFree(&picture); WebPMemoryWriterClear(&result) }
        guard WebPPictureImportBGRX(&picture, pixels.assumingMemoryBound(to: UInt8.self), Int32(canvas.bytesPerRow)) != 0 else { return nil }
        return withUnsafeMutablePointer(to: &result) { sink in
            picture.writer = WebPMemoryWrite; picture.custom_ptr = UnsafeMutableRawPointer(sink)
            guard WebPEncode(&config, &picture) != 0, let bytes = sink.pointee.mem else { return nil }
            return Data(bytes: bytes, count: sink.pointee.size)
        }
        #else
        // The trials in Tests are compiled without the package.
        return nil
        #endif
    }
}
