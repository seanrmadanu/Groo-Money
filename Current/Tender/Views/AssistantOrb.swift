import ImageIO
import SwiftUI
import UIKit

struct AssistantOrb: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase
    @State private var animation: UIImage?
    @State private var poster: UIImage?
    var size: CGFloat = 104
    var isPlaying = true

    @MainActor private static let animationCache = NSCache<NSString, UIImage>()

    var body: some View {
        Group {
            if let poster {
                Playback(image: (isPlaying && phase == .active && !reduceMotion ? animation : nil) ?? poster)
            } else {
                Image(systemName: "sparkles")
                    .font(.system(size: 32))
                    .foregroundStyle(.cyan)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: size, height: size)
        .background(.black)
        .mask {
            RadialGradient(stops: [.init(color: .black, location: 0.86), .init(color: .clear, location: 1)],
                center: .center, startRadius: 0, endRadius: size / 2)
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
        .task(id: reduceMotion) {
            let cacheKey: NSString = "AssistantOrb"
            if let cached = Self.animationCache.object(forKey: cacheKey), let first = cached.images?.first {
                poster = first
                animation = reduceMotion ? nil : cached
                return
            }
            guard let url = Bundle.main.url(forResource: "AssistantOrb", withExtension: "gif") else { return }
            let firstFrameOnly = reduceMotion
            let loading = Task.detached(priority: .utility) { Frames.load(url: url, firstFrameOnly: firstFrameOnly) }
            let frames = await withTaskCancellationHandler { await loading.value } onCancel: { loading.cancel() }
            guard !Task.isCancelled, let frames else { return }
            let images = frames.images.map { UIImage(cgImage: $0) }
            poster = images.first
            animation = images.count > 1 ? UIImage.animatedImage(with: images, duration: frames.duration) : nil
            if let animation { Self.animationCache.setObject(animation, forKey: cacheKey) }
        }
    }

    private struct Playback: UIViewRepresentable {
        let image: UIImage

        func makeUIView(context: Context) -> UIImageView {
            let view = UIImageView()
            view.contentMode = .scaleAspectFit
            return view
        }

        func updateUIView(_ view: UIImageView, context: Context) {
            if view.image !== image { view.image = image }
        }

        func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIImageView, context: Context) -> CGSize? {
            guard let width = proposal.width, let height = proposal.height else { return nil }
            // Fit the GIF canvas, including its outer halo, into the orb's frame.
            return CGSize(width: width, height: height)
        }
    }

    private struct Frames: Sendable {
        let images: [CGImage]
        let duration: TimeInterval

        static func load(url: URL, firstFrameOnly: Bool) -> Frames? {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            let options = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: 192
            ] as CFDictionary
            let count = firstFrameOnly ? min(1, CGImageSourceGetCount(source)) : CGImageSourceGetCount(source)
            var images: [CGImage] = []
            for index in 0..<count {
                guard !Task.isCancelled else { return nil }
                if let image = CGImageSourceCreateThumbnailAtIndex(source, index, options) { images.append(image) }
            }

            // This asset uses a uniform frame delay.
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
            let gif = properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            let delay = gif?[kCGImagePropertyGIFDelayTime] as? TimeInterval ?? 0.04
            return Frames(images: images, duration: delay * Double(images.count))
        }
    }
}
