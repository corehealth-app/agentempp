import CoreGraphics
import Foundation

/// Small in-memory cache of decoded photo thumbnails, keyed by the staged
/// file. The composer and the sent bubble show the same picture without
/// decoding it twice. Never written to disk; emptied when the app goes to
/// the background, when a photo leaves the composer, on logout and on an
/// account change.
final class FlowChatThumbnailCache: @unchecked Sendable {
  static let shared = FlowChatThumbnailCache()
  static let limit = 12

  private let cache: NSCache<NSURL, CGImage> = {
    let cache = NSCache<NSURL, CGImage>()
    cache.countLimit = FlowChatThumbnailCache.limit
    return cache
  }()

  private let lock = NSLock()
  private var generationValue: UInt64 = 0

  /// Changes on every `removeAll`; a decode that started before a logout or
  /// account change cannot put its picture back afterwards.
  var generation: UInt64 { lock.withLock { generationValue } }
  func image(for url: URL) -> CGImage? { cache.object(forKey: url as NSURL) }
  func store(_ image: CGImage, for url: URL, generation: UInt64? = nil) {
    lock.withLock {
      if let generation, generation != generationValue { return }
      cache.setObject(image, forKey: url as NSURL)
    }
  }
  func removeAll() {
    lock.withLock {
      generationValue &+= 1
      cache.removeAllObjects()
    }
  }
}
