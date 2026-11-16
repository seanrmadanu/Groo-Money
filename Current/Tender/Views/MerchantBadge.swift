import ImageIO
import SwiftUI
import UIKit

struct MerchantBadge: View {
    let name: String
    var logoURL: URL? = nil
    @State private var loadedURL: URL?
    @State private var logo: UIImage?

    private var initials: String {
        let words = name.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        let abbreviation = words.count > 1
            ? words.prefix(2).compactMap(\.first).map(String.init).joined()
            : String(words.first?.prefix(2) ?? "")
        return abbreviation.isEmpty ? "?" : abbreviation.uppercased()
    }

    var body: some View {
        Group {
            if loadedURL == logoURL, let logo {
                Image(uiImage: logo).resizable().scaledToFit()
                    .background(.white)
            } else {
                Text(initials).font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundStyle(Ink.green)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Ink.periodControl)
            }
        }
        .frame(width: 38, height: 38)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .accessibilityHidden(true)
        .task(id: logoURL) {
            let url = logoURL
            let image = await MerchantLogoImages.shared.image(at: url)
            guard !Task.isCancelled else { return }
            loadedURL = url
            logo = image
        }
    }
}

@MainActor
private final class MerchantLogoImages {
    static let shared = MerchantLogoImages()
    private let cache = NSCache<NSURL, UIImage>()
    private var inFlight: [URL: Task<UIImage?, Never>] = [:]
    private let session: URLSession

    private init() {
        cache.countLimit = 150
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 5
        configuration.timeoutIntervalForResource = 8
        session = URLSession(configuration: configuration, delegate: LogoSessionDelegate(), delegateQueue: nil)
    }

    func image(at candidate: URL?) async -> UIImage? {
        guard let url = MerchantBrand.logoURL(candidate?.absoluteString) else { return nil }
        if let image = cache.object(forKey: url as NSURL) { return image }
        if let pending = inFlight[url] { return await pending.value }
        let task = Task { await Self.fetch(url, session: session) }
        inFlight[url] = task
        let image = await task.value
        inFlight[url] = nil
        if let image { cache.setObject(image, forKey: url as NSURL) }
        return image
    }

    private nonisolated static func fetch(_ url: URL, session: URLSession) async -> UIImage? {
        let limit = 96 * 1024
        guard let (bytes, response) = try? await session.bytes(from: url),
              let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.mimeType == "image/png", http.expectedContentLength <= Int64(limit) else { return nil }
        var data = Data()
        do {
            for try await byte in bytes {
                guard data.count < limit else { return nil }
                data.append(byte)
            }
        } catch { return nil }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetType(source) as String? == "public.png",
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, (1...256).contains(width),
              let height = properties[kCGImagePropertyPixelHeight] as? Int, (1...256).contains(height),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        return UIImage(cgImage: image)
    }
}

private final class LogoSessionDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
