import AppKit
import CoreImage

@MainActor
final class WallpaperService: ObservableObject {
    @Published private(set) var blurredWallpaper: NSImage?

    private var lastCacheKey: String?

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

        let targetRadius = CGFloat(max(2, blurRadius))

        Task.detached(priority: .userInitiated) {
            let renderedCG = Self.renderBlurredWallpaperCG(from: url, radius: targetRadius)
            await MainActor.run { [weak self] in
                guard let self, self.lastCacheKey == cacheKey else { return }
                if let renderedCG {
                    self.blurredWallpaper = NSImage(
                        cgImage: renderedCG,
                        size: NSSize(width: renderedCG.width, height: renderedCG.height)
                    )
                } else {
                    self.blurredWallpaper = nil
                }
            }
        }
    }

    private nonisolated static func renderBlurredWallpaperCG(
        from url: URL,
        radius: CGFloat
    ) -> CGImage? {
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

        let targetWidth: CGFloat = 960
        let scale = min(1.0, targetWidth / originalExtent.width)
        let scaled = ciInput.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let scaledExtent = scaled.extent

        let effectiveRadius = radius * scale * 1.4
        guard let blurFilter = CIFilter(name: "CIGaussianBlur") else { return nil }
        blurFilter.setValue(scaled.clampedToExtent(), forKey: kCIInputImageKey)
        blurFilter.setValue(effectiveRadius, forKey: kCIInputRadiusKey)

        let context = CIContext(options: [.useSoftwareRenderer: false])
        guard let blurred = blurFilter.outputImage?.cropped(to: scaledExtent) else {
            return nil
        }
        return context.createCGImage(blurred, from: scaledExtent)
    }
}
