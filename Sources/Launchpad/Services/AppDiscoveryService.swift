import AppKit
import Foundation

final class AppDiscoveryService: Sendable {
    private static let selfBundleID = "com.local.maclaunchpad"

    func discoverApps() -> [AppEntry] {
        let fm = FileManager.default
        let homeApps = fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications")
        let selfPath = Bundle.main.bundleURL.resolvingSymlinksInPath().path

        let roots: [(URL, Bool, Int)] = [
            (URL(fileURLWithPath: "/System/Volumes/Preboot/Cryptexes/App/System/Applications"), false, 1),
            (URL(fileURLWithPath: "/System/Applications"), false, 1),
            (URL(fileURLWithPath: "/System/Applications/Utilities"), true, 1),
            (URL(fileURLWithPath: "/Applications"), false, 2),
            (homeApps, false, 2)
        ]

        var seenPaths = Set<String>()
        var seenBundleIDs = Set<String>()
        var entries: [AppEntry] = []

        for (root, isUtilityRoot, maxDepth) in roots {
            guard fm.fileExists(atPath: root.path) else { continue }
            scanDirectory(
                root,
                currentDepth: 1,
                maxDepth: maxDepth,
                isUtilityContext: isUtilityRoot,
                selfPath: selfPath,
                seenPaths: &seenPaths,
                seenBundleIDs: &seenBundleIDs,
                results: &entries
            )
        }

        return entries
    }

    private func scanDirectory(
        _ directory: URL,
        currentDepth: Int,
        maxDepth: Int,
        isUtilityContext: Bool,
        selfPath: String,
        seenPaths: inout Set<String>,
        seenBundleIDs: inout Set<String>,
        results: inout [AppEntry]
    ) {
        let fm = FileManager.default
        guard let contents = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey, .isHiddenKey],
            options: [.skipsHiddenFiles]
        ) else {
            return
        }

        for url in contents {
            let ext = url.pathExtension.lowercased()
            if ext == "app" {
                let canonicalPath = url.resolvingSymlinksInPath().path
                if canonicalPath == selfPath { continue }
                if seenPaths.contains(canonicalPath) { continue }

                let bundle = Bundle(url: url)
                let bundleID = bundle?.bundleIdentifier

                if bundleID == Self.selfBundleID { continue }
                // Skip macOS 26/27 replacement Apps.app if user prefers pure Launchpad, or keep?
                // Keep all standard apps except duplicates and background-only helpers.
                if let info = bundle?.infoDictionary,
                   let bgOnly = info["LSBackgroundOnly"] as? Bool, bgOnly {
                    continue
                }

                // Deduplicate Safari or symlinked apps by bundleID
                if let bundleID, !bundleID.isEmpty {
                    if seenBundleIDs.contains(bundleID) { continue }
                    seenBundleIDs.insert(bundleID)
                }
                seenPaths.insert(canonicalPath)

                let displayName = fm.displayName(atPath: url.path)
                    .replacingOccurrences(of: ".app", with: "", options: [.anchored, .backwards])
                let englishName = url.deletingPathExtension().lastPathComponent

                let stableID: String
                if let bundleID, !bundleID.isEmpty {
                    stableID = bundleID
                } else {
                    stableID = canonicalPath
                }

                let isUtil = isUtilityContext || directory.lastPathComponent.lowercased() == "utilities"
                results.append(
                    AppEntry(
                        id: stableID,
                        bundleID: bundleID,
                        path: url.path,
                        name: displayName.isEmpty ? englishName : displayName,
                        englishName: englishName,
                        isUtility: isUtil
                    )
                )
            } else if currentDepth < maxDepth {
                // Recurse into non-package subdirectories (e.g., /Applications/Adobe Photoshop 2027)
                let resourceValues = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
                if resourceValues?.isDirectory == true && resourceValues?.isPackage != true {
                    let subName = url.lastPathComponent
                    if subName == "Utilities" && directory.path == "/System/Applications" {
                        // Already scanned explicitly with isUtility = true
                        continue
                    }
                    scanDirectory(
                        url,
                        currentDepth: currentDepth + 1,
                        maxDepth: maxDepth,
                        isUtilityContext: isUtilityContext || subName.lowercased() == "utilities",
                        selfPath: selfPath,
                        seenPaths: &seenPaths,
                        seenBundleIDs: &seenBundleIDs,
                        results: &results
                    )
                }
            }
        }
    }
}

@MainActor
final class AppIconCache: ObservableObject {
    static let shared = AppIconCache()
    private var cache: [String: NSImage] = [:]

    func icon(for path: String) -> NSImage {
        if let cached = cache[path] {
            return cached
        }
        let baked = Self.renderBakedIcon(for: path)
        cache[path] = baked
        return baked
    }

    func preload(apps: [AppEntry]) {
        let missingPaths = apps.map(\.path).filter { cache[$0] == nil }
        guard !missingPaths.isEmpty else { return }

        // Render first page synchronously for instant display, rest asynchronously off-main-thread
        let immediate = Array(missingPaths.prefix(40))
        for path in immediate {
            cache[path] = Self.renderBakedIcon(for: path)
        }

        let remaining = Array(missingPaths.dropFirst(40))
        guard !remaining.isEmpty else { return }
        Task.detached(priority: .utility) {
            var batch: [(String, CGImage)] = []
            batch.reserveCapacity(remaining.count)
            for path in remaining {
                if let cg = Self.renderBakedCGImage(for: path) {
                    batch.append((path, cg))
                }
            }
            let finishedBatch = batch
            await MainActor.run {
                for (path, cg) in finishedBatch {
                    if AppIconCache.shared.cache[path] == nil {
                        AppIconCache.shared.cache[path] = NSImage(cgImage: cg, size: NSSize(width: 128, height: 128))
                    }
                }
            }
        }
    }

    func clear() {
        cache.removeAll()
    }

    private nonisolated static func renderBakedIcon(for path: String) -> NSImage {
        if let cg = renderBakedCGImage(for: path) {
            return NSImage(cgImage: cg, size: NSSize(width: 128, height: 128))
        }
        let fallback = NSWorkspace.shared.icon(forFile: path)
        fallback.size = NSSize(width: 128, height: 128)
        return fallback
    }

    /// Pre-rasterizes the multi-resolution ICNS icon into a single 256x256 Retina CGImage
    /// with a subtle baked drop shadow so SwiftUI/Metal blits icons at 120fps with zero live blur cost.
    private nonisolated static func renderBakedCGImage(for path: String) -> CGImage? {
        let source = NSWorkspace.shared.icon(forFile: path)
        let pixelSize = 256
        let padding: CGFloat = 16
        let drawSize = CGFloat(pixelSize) - padding * 2

        var proposed = NSRect(x: 0, y: 0, width: pixelSize, height: pixelSize)
        guard let sourceCG = source.cgImage(forProposedRect: &proposed, context: nil, hints: nil) else {
            return nil
        }

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let cg = CGContext(
            data: nil,
            width: pixelSize,
            height: pixelSize,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return sourceCG
        }

        cg.interpolationQuality = .high
        cg.setShadow(
            offset: CGSize(width: 0, height: -6),
            blur: 14,
            color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.34)
        )
        cg.draw(sourceCG, in: CGRect(x: padding, y: padding + 2, width: drawSize, height: drawSize))
        return cg.makeImage()
    }
}

final class DirectoryWatcher {
    private var sources: [DispatchSourceFileSystemObject] = []
    private var fileDescriptors: [Int32] = []
    private var debounceWorkItem: DispatchWorkItem?
    private let queue = DispatchQueue(label: "com.local.maclaunchpad.dirwatcher", qos: .utility)

    init(paths: [String], onChange: @escaping @Sendable () -> Void) {
        for path in paths {
            let fd = open(path, O_EVTONLY)
            guard fd >= 0 else { continue }
            fileDescriptors.append(fd)

            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fd,
                eventMask: [.write, .delete, .rename, .extend],
                queue: queue
            )
            source.setEventHandler { [weak self] in
                guard let self else { return }
                self.debounceWorkItem?.cancel()
                let work = DispatchWorkItem {
                    onChange()
                }
                self.debounceWorkItem = work
                self.queue.asyncAfter(deadline: .now() + 1.0, execute: work)
            }
            source.setCancelHandler {
                close(fd)
            }
            source.resume()
            sources.append(source)
        }
    }

    deinit {
        debounceWorkItem?.cancel()
        for source in sources {
            source.cancel()
        }
    }
}
