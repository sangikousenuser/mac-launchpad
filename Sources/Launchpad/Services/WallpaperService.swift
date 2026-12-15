import AppKit
import CoreImage

@MainActor
final class WallpaperService: ObservableObject {
    @Published private(set) var blurredWallpaper: NSImage?

    private var lastCacheKey: String?
    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    func refresh(for screen: NSScreen?, blurRadius: Double) {
        guard let screen = screen ?? NSScreen.main else { return }
        guard let url = NSWorkspace.shared.desktopImageURL(for: screen) else {
            blurredWallpaper = nil
            lastCacheKey = nil
            return
        }

        let roundedRadius = Int(blurRadius.rounded())
        let cacheKey = "\(url.path)|\(roundedRadius)"
        if cacheKey == lastCacheKey, blurredWallpaper != nil {
            return
        }
        lastCacheKey = cacheKey

        let context = ciContext
        let targetRadius = CGFloat(max(2, blurRadius))

        Task.detached(priority: .userInitiated) {
            let rendered = Self.renderBlurredWallpaper(from: url, radius: targetRadius, context: context)
            await MainActor.run { [weak self] in
                guard let self, self.lastCacheKey == cacheKey else { return }
                self.blurredWallpaper = rendered
            }
        }
    }

    private nonisolated static func renderBlurredWallpaper(
        from url: URL,
        radius: CGFloat,
        context: CIContext
    ) -> NSImage? {
        // Load static image or first frame of HEIC dynamic wallpaper
        guard let sourceImage = NSImage(contentsOf: url) else {
            return nil
        }

        var proposedRect = CGRect(origin: .zero, size: sourceImage.size)
        guard let cgImage = sourceImage.cgImage(forProposedRect: &proposedRect, context: nil, hints: nil) else {
            return nil
        }

        let ciInput = CIImage(cgImage: cgImage)
        let originalExtent = ciInput.extent
        guard originalExtent.width > 0 && originalExtent.height > 0 else { return nil }

        // Downscale to ~960px wide before blurring for instant speed & low memory
        let targetWidth: CGFloat = 960
        let scale = min(1.0, targetWidth / originalExtent.width)
        let scaled = ciInput.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let scaledExtent = scaled.extent

        let effectiveRadius = radius * scale * 1.4
        guard let blurFilter = CIFilter(name: "CIGaussianBlur") else { return nil }
        blurFilter.setValue(scaled.clampedToExtent(), forKey: kCIInputImageKey)
        blurFilter.setValue(effectiveRadius, forKey: kCIInputRadiusKey)

        guard let blurred = blurFilter.outputImage?.cropped(to: scaledExtent),
              let outputCG = context.createCGImage(blurred, from: scaledExtent) else {
            return nil
        }

        return NSImage(cgImage: outputCG, size: NSSize(width: scaledExtent.width, height: scaledExtent.height))
    }
}
