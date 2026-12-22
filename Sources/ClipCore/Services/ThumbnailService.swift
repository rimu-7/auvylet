import Foundation
import AppKit
import ImageIO
import CoreGraphics
import CryptoKit

/// Ultra-low memory image thumbnailing engine utilizing ImageIO direct streaming
/// Decodes ONLY the requested 80x80px thumbnail directly from raw compressed bytes without
/// creating heavy NSImage objects or decoding full 4K resolutions into memory.
public enum ThumbnailService {
    public static var thumbnailsDirectoryURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let fluxDir = appSupport.appendingPathComponent("FluxBar/Thumbnails", isDirectory: true)
        let legacyDir = appSupport.appendingPathComponent("NotchKit/Thumbnails", isDirectory: true)
        let dir = FileManager.default.fileExists(atPath: legacyDir.path) ? legacyDir : fluxDir
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [
                .posixPermissions: 0o700
            ])
        }
        return dir
    }

    /// Creates an 80x80 compressed PNG thumbnail directly from image data inside an autoreleasepool.
    /// Memory footprint is <50 KB even for 100+ megapixel or 4K/8K images.
    public static func createDownsampledThumbnailData(from data: Data, maxPixelSize: Int = 80) -> Data? {
        autoreleasepool {
            let sourceOptions: [CFString: Any] = [
                kCGImageSourceShouldCache: false
            ]
            guard let imageSource = CGImageSourceCreateWithData(data as CFData, sourceOptions as CFDictionary) else {
                return nil
            }

            let thumbnailOptions: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
            ]

            guard let thumbnailCGImage = CGImageSourceCreateThumbnailAtIndex(imageSource, 0, thumbnailOptions as CFDictionary) else {
                return nil
            }

            let destData = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(destData, "public.png" as CFString, 1, nil) else {
                return nil
            }
            CGImageDestinationAddImage(destination, thumbnailCGImage, nil)
            guard CGImageDestinationFinalize(destination) else {
                return nil
            }
            return destData as Data
        }
    }

    private static let header = Data("FCT1".utf8)

    static func protectLegacyFiles(in directory: URL, using encryption: ClipEncryptionManager) throws {
        for url in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        where url.pathExtension == "png" {
            let hash = url.deletingPathExtension().lastPathComponent
            guard hash.count == 64, hash.allSatisfy(\.isHexDigit) else { continue }
            let bytes = try Data(contentsOf: url)
            if bytes.starts(with: header) { continue }
            guard ClipBlobManager.computeHash(data: bytes) == hash else {
                throw DatabaseError(message: "A clipboard thumbnail could not be verified.")
            }
            try save(bytes, to: url, using: encryption)
        }
    }

    private static func save(_ data: Data, to url: URL, using encryption: ClipEncryptionManager) throws {
        let encrypted = try encryption.encrypt(data: data)
        try (header + encrypted).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    public static func generateAndSaveThumbnail(from data: Data, maxPixelSize: Int = 80) -> String? {
        guard let thumb = createDownsampledThumbnailData(from: data, maxPixelSize: maxPixelSize) else { return nil }
        let filename = ClipBlobManager.computeHash(data: thumb) + ".png"
        let url = thumbnailsDirectoryURL.appendingPathComponent(filename)
        do {
            try save(thumb, to: url, using: .shared)
            return filename
        } catch { return nil }
    }

    static func read(_ url: URL, using encryption: ClipEncryptionManager) throws -> Data {
        let bytes = try Data(contentsOf: url)
        guard bytes.starts(with: header) else { throw ClipEncryptionManager.EncryptionError.decryptionFailed }
        return try encryption.decrypt(data: bytes.dropFirst(header.count))
    }

    public static func loadThumbnail(filename: String) -> NSImage? {
        guard filename == (filename as NSString).lastPathComponent,
              let data = try? read(thumbnailsDirectoryURL.appendingPathComponent(filename), using: .shared) else { return nil }
        return NSImage(data: data)
    }
}
