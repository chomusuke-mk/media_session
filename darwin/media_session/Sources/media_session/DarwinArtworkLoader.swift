import CoreGraphics
import Foundation
import ImageIO
import MediaPlayer

#if os(iOS)
  import UIKit
#elseif os(macOS)
  import AppKit
#endif

/// Asynchronous bounded artwork decoder and memory cache producing platform-native
/// `MPMediaItemArtwork` thumbnails from URLs, local files, `data:` URIs, Flutter
/// asset paths, or raw encoded byte buffers.
internal final class DarwinArtworkLoader {
  private static let tag = "artwork"

  private let logger: DarwinMediaLogger
  private let maxPixelSize: Int
  private let maxDownloadBytes: Int
  private let assetResolver: ((String) -> URL?)?
  private let urlSession: URLSession
  private let cache = NSCache<NSString, MPMediaItemArtwork>()

  /// Creates a `DarwinArtworkLoader`.
  ///
  /// - Parameters:
  ///   - logger: Shared ``DarwinMediaLogger`` for diagnostic output.
  ///   - maxPixelSize: Maximum width or height in pixels for downscaled images.
  ///   - maxDownloadBytes: Upper payload limit for remote HTTP(S) downloads.
  ///   - assetResolver: Optional callback resolving Flutter asset paths to bundle URLs.
  ///   - urlSession: URL session used for remote image fetches.
  init(
    logger: DarwinMediaLogger,
    maxPixelSize: Int = 512,
    maxDownloadBytes: Int = 10 * 1024 * 1024,
    assetResolver: ((String) -> URL?)? = nil,
    urlSession: URLSession = .shared
  ) {
    self.logger = logger
    self.maxPixelSize = max(1, maxPixelSize)
    self.maxDownloadBytes = max(1, maxDownloadBytes)
    self.assetResolver = assetResolver
    self.urlSession = urlSession
    self.cache.countLimit = 8
  }

  /// Computes a stable cache identifier for `item`'s artwork source, or `nil`
  /// when `item` carries neither bytes nor URI artwork.
  ///
  /// - Parameter item: Candidate `WireMediaItem`.
  /// - Returns: Deterministic cache key string, or `nil`.
  func cacheKey(for item: WireMediaItem) -> String? {
    if let uri = item.artworkUri, !uri.isEmpty {
      return "uri:\(uri)"
    }
    if let data = item.artworkBytes?.data, !data.isEmpty {
      return "bytes:\(data.count):\(fnv1a64Hex(data))"
    }
    return nil
  }

  /// Returns a cached artwork object for `key` when already decoded in RAM.
  ///
  /// - Parameter key: Deterministic key from ``cacheKey(for:)``.
  /// - Returns: Cached `MPMediaItemArtwork`, or `nil` on a cache miss.
  func cachedArtwork(forKey key: String) -> MPMediaItemArtwork? {
    return cache.object(forKey: key as NSString)
  }

  /// Loads and downscales `MPMediaItemArtwork` for `item`, serving from memory
  /// cache when available.
  ///
  /// - Parameter item: Active `WireMediaItem`.
  /// - Returns: Resolved `MPMediaItemArtwork`, or `nil` if unavailable or invalid.
  func loadArtwork(for item: WireMediaItem) async -> MPMediaItemArtwork? {
    guard let key = cacheKey(for: item) else {
      return nil
    }
    if let cached = cache.object(forKey: key as NSString) {
      logger.verbose(tag: Self.tag) { "Artwork cache hit (\(key))" }
      return cached
    }

    let rawData: Data?
    if let bytes = item.artworkBytes?.data, !bytes.isEmpty {
      rawData = bytes
    } else if let uri = item.artworkUri, !uri.isEmpty {
      rawData = await fetchImageData(from: uri)
    } else {
      rawData = nil
    }

    guard let imageData = rawData, !imageData.isEmpty else {
      return nil
    }

    guard let cgImage = decodeCGImage(from: imageData) else {
      logger.warning(tag: Self.tag) {
        "Unable to decode artwork payload (\(key))"
      }
      return nil
    }

    let artwork = makeArtwork(from: cgImage)
    cache.setObject(artwork, forKey: key as NSString)
    return artwork
  }

  /// Evicts all in-memory decoded artwork entries.
  func clearCache() {
    cache.removeAllObjects()
  }

  private func fetchImageData(from rawSource: String) async -> Data? {
    let trimmed = rawSource.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }

    if let url = URL(string: trimmed), let scheme = url.scheme?.lowercased() {
      switch scheme {
      case "http", "https":
        return await downloadRemoteData(from: url)
      case "file":
        return readLocalFile(at: url)
      case "data":
        return try? Data(contentsOf: url)
      case "asset", "package":
        return resolveFlutterAsset(trimmed)
      default:
        logger.debug(tag: Self.tag) {
          "Unsupported Darwin artwork URI scheme '\(scheme)'"
        }
        return nil
      }
    }

    if trimmed.hasPrefix("/") {
      return readLocalFile(at: URL(fileURLWithPath: trimmed))
    }

    if let assetData = resolveFlutterAsset(trimmed) {
      return assetData
    }

    return readLocalFile(at: URL(fileURLWithPath: trimmed))
  }

  private func resolveFlutterAsset(_ rawPath: String) -> Data? {
    let normalized: String
    if rawPath.hasPrefix("asset://") {
      normalized = String(rawPath.dropFirst("asset://".count))
    } else {
      normalized = rawPath
    }
    guard let assetUrl = assetResolver?(normalized) else {
      return nil
    }
    return readLocalFile(at: assetUrl)
  }

  private func readLocalFile(at fileUrl: URL) -> Data? {
    do {
      return try Data(contentsOf: fileUrl, options: [.mappedIfSafe])
    } catch {
      logger.debug(tag: Self.tag) {
        "Failed reading local artwork file '\(fileUrl.path)': \(error.localizedDescription)"
      }
      return nil
    }
  }

  private func downloadRemoteData(from url: URL) async -> Data? {
    var request = URLRequest(url: url)
    request.timeoutInterval = 10.0
    do {
      let (data, response) = try await urlSession.data(for: request)
      guard !Task.isCancelled else { return nil }
      if let httpResponse = response as? HTTPURLResponse,
        !(200...299).contains(httpResponse.statusCode)
      {
        logger.warning(tag: Self.tag) {
          "Artwork download returned HTTP \(httpResponse.statusCode) for \(url.absoluteString)"
        }
        return nil
      }
      if data.count > maxDownloadBytes {
        logger.warning(tag: Self.tag) {
          "Artwork download exceeded limit (\(data.count) > \(maxDownloadBytes) bytes)"
        }
        return nil
      }
      return data
    } catch {
      if !Task.isCancelled {
        logger.warning(tag: Self.tag) {
          "Artwork download failed for \(url.absoluteString): \(error.localizedDescription)"
        }
      }
      return nil
    }
  }

  private func decodeCGImage(from data: Data) -> CGImage? {
    let sourceOptions: [CFString: Any] = [
      kCGImageSourceShouldCache: false
    ]
    if let source = CGImageSourceCreateWithData(
      data as CFData,
      sourceOptions as CFDictionary
    ) {
      let thumbnailOptions: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceShouldCacheImmediately: true,
      ]
      if let thumbnail = CGImageSourceCreateThumbnailAtIndex(
        source,
        0,
        thumbnailOptions as CFDictionary
      ) {
        return thumbnail
      }
      if let direct = CGImageSourceCreateImageAtIndex(source, 0, nil) {
        return direct
      }
    }

    #if os(iOS)
      return UIImage(data: data)?.cgImage
    #elseif os(macOS)
      if let nsImage = NSImage(data: data) {
        var rect = CGRect(origin: .zero, size: nsImage.size)
        return nsImage.cgImage(forProposedRect: &rect, context: nil, hints: nil)
      }
      return nil
    #endif
  }

  private func makeArtwork(from cgImage: CGImage) -> MPMediaItemArtwork {
    let bounds = CGSize(width: cgImage.width, height: cgImage.height)
    return MPMediaItemArtwork(boundsSize: bounds) { @Sendable _ in
      #if os(iOS)
        return UIImage(cgImage: cgImage)
      #elseif os(macOS)
        return NSImage(cgImage: cgImage, size: bounds)
      #endif
    }
  }

  private func fnv1a64Hex(_ data: Data) -> String {
    var hash: UInt64 = 0xcbf29ce484222325
    let prime: UInt64 = 0x100000001b3
    data.withUnsafeBytes { rawBuffer in
      for byte in rawBuffer {
        hash ^= UInt64(byte)
        hash &*= prime
      }
    }
    let hex = String(hash, radix: 16, uppercase: false)
    if hex.count >= 16 {
      return hex
    }
    return String(repeating: "0", count: 16 - hex.count) + hex
  }
}
