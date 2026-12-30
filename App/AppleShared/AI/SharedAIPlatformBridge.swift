#if os(iOS) || os(macOS)
import Foundation
import SwiftUI
import ImageIO
import UniformTypeIdentifiers
#if canImport(Vision)
import Vision
#endif
import DokiCore
import DokiUI
import DokiAI
import DokiAppCore
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

// MARK: - Cross-Platform Theme Tokens

enum SharedAITheme {
    static let accent: Color = DokiTheme.accent
    static let ratingGold = Color(dokiHex: "F5A623")

    static let sparkleGradient = LinearGradient(
        colors: [
            Color(dokiHex: "FF5C93"),
            DokiTheme.accent,
            Color(dokiHex: "8B7CFF")
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static func surface(for scheme: ColorScheme) -> Color {
        #if os(iOS)
        return IOSPalette.surface(for: scheme)
        #else
        return MacDesignTokens.surface1(for: scheme, reduceTransparency: true)
        #endif
    }

    static func secondaryCTABackground(for scheme: ColorScheme) -> Color {
        #if os(iOS)
        return IOSPalette.secondaryCTABackground(for: scheme)
        #else
        return MacDesignTokens.surface2(for: scheme, reduceTransparency: true)
        #endif
    }

    static func hairline(for scheme: ColorScheme) -> Color {
        #if os(iOS)
        return IOSPalette.hairline(for: scheme)
        #else
        return MacDesignTokens.hairline(for: scheme, hovering: false)
        #endif
    }

    static func background(for scheme: ColorScheme, pureBlack: Bool) -> Color {
        #if os(iOS)
        return IOSPalette.background(for: scheme, pureBlack: pureBlack)
        #else
        if scheme == .dark {
            return pureBlack ? .black : Color(nsColor: .windowBackgroundColor)
        }
        return Color(nsColor: .windowBackgroundColor)
        #endif
    }
}

// MARK: - Clipboard Bridge

enum SharedAIClipboard {
    @MainActor
    static func copy(_ text: String) {
        #if os(iOS)
        UIPasteboard.general.string = text
        #elseif os(macOS)
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        #endif
    }

    #if os(iOS)
    @MainActor
    static func readClipboardImageData() -> Data? {
        guard UIPasteboard.general.hasImages,
              let image = UIPasteboard.general.image else {
            return nil
        }
        return image.jpegData(compressionQuality: 0.86) ?? image.pngData()
    }
    #elseif os(macOS)
    @MainActor
    static func readClipboardImageData() -> Data? {
        let pb = NSPasteboard.general
        if let image = NSImage(pasteboard: pb),
           let tiff = image.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff),
           let jpeg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.86]) {
            return jpeg
        }
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] {
            for url in urls {
                if let type = UTType(filenameExtension: url.pathExtension),
                   type.conforms(to: .image),
                   let data = try? Data(contentsOf: url) {
                    return data
                }
            }
        }
        return nil
    }
    #endif
}

// MARK: - Bounded Attachment Thumbnail Cache & Offline Vision OCR

@MainActor
enum SharedAIAttachmentImageCache {
    #if os(iOS)
    private static let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 32
        return c
    }()

    static func image(for messageID: String, base64Data: String) -> UIImage? {
        guard !base64Data.isEmpty else { return nil }
        let key = messageID as NSString
        if let hit = cache.object(forKey: key) { return hit }
        guard let data = Data(base64Encoded: base64Data),
              let img = UIImage(data: data) else { return nil }
        cache.setObject(img, forKey: key)
        return img
    }
    #elseif os(macOS)
    private static let cache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 32
        return c
    }()

    static func image(for messageID: String, base64Data: String) -> NSImage? {
        guard !base64Data.isEmpty else { return nil }
        let key = messageID as NSString
        if let hit = cache.object(forKey: key) { return hit }
        guard let data = Data(base64Encoded: base64Data),
              let img = NSImage(data: data) else { return nil }
        cache.setObject(img, forKey: key)
        return img
    }
    #endif
}

enum SharedAIVisionOCR {
    /// Offline Apple Vision OCR supporting Japanese, Simplified Chinese, and English
    /// so text-only models on both iOS and macOS can read signs/subtitles in screenshots.
    static func recognizeTextOffline(in cgImage: CGImage) async -> String? {
        #if canImport(Vision)
        await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.recognitionLanguages = ["ja-JP", "zh-Hans", "en-US"]
            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            do {
                try handler.perform([request])
                let lines = (request.results ?? [])
                    .compactMap { $0.topCandidates(1).first?.string }
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                let joined = lines.prefix(20).joined(separator: "\n")
                return joined.isEmpty ? nil : joined
            } catch {
                return nil
            }
        }.value
        #else
        return nil
        #endif
    }
}

// MARK: - Cross-Platform Image Codec & Cache

enum SharedAIImageCodec {
    static func decodeCGImage(from data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    static func swiftUIImage(from data: Data) -> Image? {
        #if os(iOS)
        guard let ui = UIImage(data: data) else { return nil }
        return Image(uiImage: ui)
        #elseif os(macOS)
        guard let ns = NSImage(data: data) else { return nil }
        return Image(nsImage: ns)
        #endif
    }

    static func encodeJPEGData(from cgImage: CGImage, maxLongEdge: Int = 1024, quality: CGFloat = 0.78) -> (data: Data, width: Int, height: Int)? {
        let srcW = cgImage.width
        let srcH = cgImage.height
        guard srcW > 0, srcH > 0 else { return nil }

        let longEdge = max(srcW, srcH)
        let scale = longEdge > maxLongEdge ? CGFloat(maxLongEdge) / CGFloat(longEdge) : 1.0
        let dstW = max(1, Int((CGFloat(srcW) * scale).rounded()))
        let dstH = max(1, Int((CGFloat(srcH) * scale).rounded()))

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: dstW,
            height: dstH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        ctx.interpolationQuality = .high
        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: dstW, height: dstH))
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: dstW, height: dstH))
        guard let scaled = ctx.makeImage() else { return nil }

        let outData = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(outData, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        let options: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality]
        CGImageDestinationAddImage(dest, scaled, options as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return (outData as Data, dstW, dstH)
    }

    static func makeAttachment(from cgImage: CGImage, maxLongEdge: Int = 1024, detail: String = "low", caption: String? = nil) -> AIImageAttachment? {
        guard let encoded = encodeJPEGData(from: cgImage, maxLongEdge: maxLongEdge, quality: 0.76) else { return nil }
        return AIImageAttachment(
            mimeType: "image/jpeg",
            base64Data: encoded.data.base64EncodedString(),
            detail: detail,
            caption: caption
        )
    }

    static func makeAttachment(from imageData: Data, maxLongEdge: Int = 1024, detail: String = "low", caption: String? = nil) -> AIImageAttachment? {
        guard let cg = decodeCGImage(from: imageData) else { return nil }
        return makeAttachment(from: cg, maxLongEdge: maxLongEdge, detail: detail, caption: caption)
    }

    static func prepareAttachment(
        from cgImage: CGImage,
        maxLongEdge: Int = 1024,
        detail: String = "high",
        caption: String? = nil,
        needsOCRFallback: Bool
    ) async -> AIImageAttachment? {
        guard let encoded = encodeJPEGData(from: cgImage, maxLongEdge: maxLongEdge, quality: 0.78) else { return nil }
        let ocrText: String? = needsOCRFallback ? await SharedAIVisionOCR.recognizeTextOffline(in: cgImage) : nil
        return AIImageAttachment(
            mimeType: "image/jpeg",
            base64Data: encoded.data.base64EncodedString(),
            detail: detail,
            caption: caption,
            ocrFallbackText: ocrText
        )
    }

    static func prepareAttachment(
        from imageData: Data,
        maxLongEdge: Int = 1024,
        detail: String = "high",
        caption: String? = nil,
        needsOCRFallback: Bool
    ) async -> AIImageAttachment? {
        guard let cg = decodeCGImage(from: imageData) else { return nil }
        return await prepareAttachment(
            from: cg,
            maxLongEdge: maxLongEdge,
            detail: detail,
            caption: caption,
            needsOCRFallback: needsOCRFallback
        )
    }

    /// Square center-cropped JPEG thumbnail for custom persona avatars (256x256).
    static func makeSquareAvatarJPEG(from imageData: Data, side: Int = 256) -> Data? {
        guard let cg = decodeCGImage(from: imageData) else { return nil }
        let srcW = cg.width
        let srcH = cg.height
        guard srcW > 0, srcH > 0 else { return nil }

        let cropSide = min(srcW, srcH)
        let originX = (srcW - cropSide) / 2
        let originY = (srcH - cropSide) / 2
        guard let cropped = cg.cropping(to: CGRect(x: originX, y: originY, width: cropSide, height: cropSide)) else {
            return nil
        }

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: side,
            height: side,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        ctx.interpolationQuality = .high
        ctx.setFillColor(CGColor(red: 0.98, green: 0.94, blue: 0.96, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: side, height: side))
        ctx.draw(cropped, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let finalImage = ctx.makeImage() else { return nil }

        let outData = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(outData, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(dest, finalImage, [kCGImageDestinationLossyCompressionQuality: 0.84] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return outData as Data
    }
}

// MARK: - Shared Chat Surface Palette & Motion

enum SharedAIChatStyle {
    static func userBubbleFill(scheme: ColorScheme, reduceTransparency: Bool) -> Color {
        if reduceTransparency {
            return scheme == .dark ? Color(dokiHex: "6E334E") : Color(dokiHex: "F6B8D6")
        }
        return scheme == .dark
            ? Color(dokiHex: "7B3354").opacity(0.90)
            : Color(dokiHex: "F6B4D4").opacity(0.90)
    }

    static func userBubbleText(scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.96) : Color(dokiHex: "1C1C1E")
    }

    static func assistantBubbleFill(scheme: ColorScheme, reduceTransparency: Bool) -> Color {
        if reduceTransparency {
            return SharedAITheme.surface(for: scheme)
        }
        return scheme == .dark
            ? Color.white.opacity(0.10)
            : Color.white.opacity(0.76)
    }

    static func assistantBubbleBorder(scheme: ColorScheme, reduceTransparency: Bool) -> Color {
        if reduceTransparency {
            return SharedAITheme.hairline(for: scheme)
        }
        return scheme == .dark
            ? Color.white.opacity(0.11)
            : Color.black.opacity(0.08)
    }

    static func scrollToBottomFill(scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(dokiHex: "C95C8E") : Color(dokiHex: "F5A9CC")
    }

    static func scrollToBottomForeground(scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white : Color(dokiHex: "1C1C1E")
    }
}

enum SharedAIMotion {
    enum Preset {
        case snappy
        case smooth
        case stage
        case gesture
    }

    static func animation(_ preset: Preset, reduceMotion: Bool) -> Animation {
        if reduceMotion {
            return .easeOut(duration: 0.14)
        }
        switch preset {
        case .snappy:
            return .snappy(duration: 0.28, extraBounce: 0.04)
        case .smooth:
            return .smooth(duration: 0.34)
        case .stage:
            return .spring(duration: 0.30, bounce: 0.10)
        case .gesture:
            return .interactiveSpring(response: 0.32, dampingFraction: 0.86)
        }
    }
}

struct SharedAIPressableStyle: ButtonStyle {
    var pressedScale: CGFloat = 0.975
    var pressedOpacity: Double = 0.88

    @Environment(\.dokiReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? pressedScale : 1)
            .opacity(configuration.isPressed ? pressedOpacity : 1)
            .animation(
                reduceMotion ? .easeOut(duration: 0.10) : .snappy(duration: 0.22, extraBounce: 0.02),
                value: configuration.isPressed
            )
    }
}

// MARK: - Shared Status Dots, Aura & Avatar

struct SharedAIAvatarAuraRing: View {
    let size: CGFloat
    let isActive: Bool

    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @State private var rotationAngle: Double = 0

    private var shouldAnimate: Bool {
        isActive && !reduceMotion
    }

    var body: some View {
        ZStack {
            if isActive {
                Circle()
                    .strokeBorder(
                        AngularGradient(
                            gradient: Gradient(stops: [
                                .init(color: Color(dokiHex: "FF5C93").opacity(0.88), location: 0.0),
                                .init(color: SharedAITheme.accent.opacity(0.80), location: 0.28),
                                .init(color: Color(dokiHex: "8B7CFF").opacity(0.82), location: 0.56),
                                .init(color: Color(dokiHex: "5A7CF8").opacity(0.22), location: 0.80),
                                .init(color: Color(dokiHex: "FF5C93").opacity(0.88), location: 1.0)
                            ]),
                            center: .center
                        ),
                        lineWidth: 2
                    )
                    .frame(width: size + 7, height: size + 7)
                    .rotationEffect(.degrees(shouldAnimate ? rotationAngle : 0))
                    .opacity(scheme == .dark ? 0.88 : 0.72)
                    .transition(.opacity.combined(with: .scale(scale: 0.92)))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .animation(.easeInOut(duration: 0.28), value: isActive)
        .onAppear { syncAnimation(active: shouldAnimate) }
        .onChange(of: shouldAnimate) { _, active in syncAnimation(active: active) }
    }

    private func syncAnimation(active: Bool) {
        if active {
            rotationAngle = 0
            withAnimation(.linear(duration: 2.8).repeatForever(autoreverses: false)) {
                rotationAngle = 360
            }
        } else {
            rotationAngle = 0
        }
    }
}

struct SharedAIProcessPulseDot: View {
    var tint: Color = SharedAITheme.accent
    var size: CGFloat = 7

    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var isExpanded = false

    var body: some View {
        ZStack {
            Circle()
                .fill(tint.opacity(0.26))
                .frame(width: size + 6, height: size + 6)
                .scaleEffect(!reduceMotion && isExpanded ? 1.15 : 0.75)
                .opacity(!reduceMotion && isExpanded ? 0.9 : 0.25)

            Circle()
                .fill(tint)
                .frame(width: size, height: size)
        }
        .frame(width: size + 6, height: size + 6)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 1.05).repeatForever(autoreverses: true)) {
                isExpanded = true
            }
        }
        .onDisappear { isExpanded = false }
        .accessibilityHidden(true)
    }
}

struct SharedAIShimmerText: View {
    let text: String
    var font: Font = .footnote
    var baseColor: Color = .secondary

    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var dimmed = false

    var body: some View {
        Text(text)
            .font(font)
            .foregroundStyle(baseColor)
            .opacity(!reduceMotion && dimmed ? 0.56 : 1.0)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 1.15).repeatForever(autoreverses: true)) {
                    dimmed = true
                }
            }
            .onDisappear { dimmed = false }
    }
}

struct SharedAIAnimatedToolStatusLabel: View {
    let status: String
    var font: Font = .footnote
    var dotTint: Color = SharedAITheme.accent
    var textColor: Color = .secondary

    @Environment(\.dokiReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 8) {
            SharedAIProcessPulseDot(tint: dotTint, size: 6.5)
            SharedAIShimmerText(text: status, font: font, baseColor: textColor)
                .lineLimit(2)
                .id(status)
                .transition(.opacity)
                .animation(SharedAIMotion.animation(.snappy, reduceMotion: reduceMotion), value: status)
        }
    }
}

@MainActor
private enum SharedAIAvatarImageCache {
    #if os(iOS)
    typealias PlatformImage = UIImage
    #elseif os(macOS)
    typealias PlatformImage = NSImage
    #endif

    private static let cache: NSCache<NSString, PlatformImage> = {
        let c = NSCache<NSString, PlatformImage>()
        c.countLimit = 24
        return c
    }()

    static func image(personaID: String, data: Data) -> Image? {
        let key = "\(personaID)|\(data.count)|\(data.prefix(16).base64EncodedString())" as NSString
        if let hit = cache.object(forKey: key) {
            #if os(iOS)
            return Image(uiImage: hit)
            #elseif os(macOS)
            return Image(nsImage: hit)
            #endif
        }
        guard let decoded = PlatformImage(data: data) else { return nil }
        cache.setObject(decoded, forKey: key)
        #if os(iOS)
        return Image(uiImage: decoded)
        #elseif os(macOS)
        return Image(nsImage: decoded)
        #endif
    }
}

struct SharedAIAvatar: View {
    let persona: AIPersona
    var size: CGFloat = 32

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Group {
            if let data = persona.customAvatarData,
               let image = SharedAIAvatarImageCache.image(personaID: persona.id, data: data) {
                image
                    .renderingMode(.original)
                    .resizable()
                    .scaledToFill()
            } else if let raw = persona.avatarURL, let url = URL(string: raw) {
                DokiArtworkView(
                    assetName: nil,
                    title: persona.name,
                    accentHex: "FB7299",
                    contentMode: .fill,
                    remoteURL: url,
                    imageAlignment: .top,
                    pixelLimit: max(120, Int(size * 3)),
                    placeholderStyle: .personBust
                )
            } else {
                ZStack {
                    LinearGradient(
                        colors: [SharedAITheme.accent.opacity(0.24), SharedAITheme.accent.opacity(0.08)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    Image(systemName: persona.isBuiltIn ? "sparkles" : "person.fill")
                        .font(.system(size: size * 0.42, weight: .semibold))
                        .foregroundStyle(SharedAITheme.accent)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(
            Circle().strokeBorder(
                scheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.06),
                lineWidth: 0.6
            )
        )
        .accessibilityHidden(true)
    }
}

// MARK: - Unified Glass Panel

struct SharedAIPanel<Content: View>: View {
    private let cornerRadius: CGFloat
    private let content: () -> Content

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceTransparency) private var reduceTransparency

    init(cornerRadius: CGFloat = 20, @ViewBuilder content: @escaping () -> Content) {
        self.cornerRadius = cornerRadius
        self.content = content
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            SharedAIChatStyle.assistantBubbleFill(scheme: scheme, reduceTransparency: reduceTransparency),
            in: shape
        )
        .overlay(
            shape.strokeBorder(
                SharedAIChatStyle.assistantBubbleBorder(scheme: scheme, reduceTransparency: reduceTransparency),
                lineWidth: 0.65
            )
        )
    }
}

struct SharedAIPanelHeader: View {
    let icon: String
    let title: String
    var detail: String? = nil
    var iconTint: Color? = nil

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(iconTint ?? .secondary)

            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Spacer(minLength: 8)

            if let detail, !detail.isEmpty {
                Text(detail)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 8)
    }
}

struct SharedAIPanelDivider: View {
    var leadingInset: CGFloat = 16

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Rectangle()
            .fill(scheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.06))
            .frame(height: 0.5)
            .padding(.leading, leadingInset)
    }
}

// MARK: - Empty Greetings & Timeline Timestamp Formatting

enum SharedAIEmptyGreetings {
    static let builtInTemplates: [String] = [
        "今天想聊点什么？",
        "来聊聊最近在追的番吧",
        "想看点什么？我陪你聊聊",
        "新番老番，都可以聊",
        "今晚想看点什么？",
        "有什么想聊的番吗？",
        "今天也一起看番吧",
        "要不要聊聊今晚的更新？",
        "我来啦，今天想聊什么？",
        "挑一部想聊的番，我们开始吧"
    ]

    static let personaTemplates: [String] = [
        "{name}在这儿呢，今天想聊点什么？",
        "我是{name}，来聊聊最近在追的番吧",
        "{name}已就位，今晚想看点什么？",
        "嗨，{name}陪你一起挑番吧",
        "今天也和{name}聊聊动画吧"
    ]

    static func greeting(for persona: AIPersona, seed: Int) -> String {
        let templates = persona.isBuiltIn ? builtInTemplates : personaTemplates
        let index = abs(seed) % templates.count
        return templates[index].replacingOccurrences(of: "{name}", with: persona.name)
    }
}

enum SharedAIChatTimestamp {
    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "HH:mm"
        return f
    }()

    private static let monthDayTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M月d日 HH:mm"
        return f
    }()

    private static let fullDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy年M月d日 HH:mm"
        return f
    }()

    static func displayLabel(for date: Date, now: Date = .now) -> String {
        let cal = Calendar.current
        if cal.isDate(date, inSameDayAs: now) {
            return timeFormatter.string(from: date)
        }
        if let yesterday = cal.date(byAdding: .day, value: -1, to: now),
           cal.isDate(date, inSameDayAs: yesterday) {
            return "昨天 \(timeFormatter.string(from: date))"
        }
        if cal.component(.year, from: date) == cal.component(.year, from: now) {
            return monthDayTimeFormatter.string(from: date)
        }
        return fullDateFormatter.string(from: date)
    }
}

// MARK: - Shared Slash Commands, @Mentions & Quote Reply Banner (Batch 3)

enum SharedAISlashCommand: String, CaseIterable, Identifiable {
    case recap = "/回顾"
    case report = "/宅力"
    case recommend = "/挑番"
    case sourceDoctor = "/找源"
    case newTopic = "/新话题"
    case clearContext = "/清上下文"
    case exportMarkdown = "/导出"

    var id: String { rawValue }

    var subtitle: String {
        switch self {
        case .recap: "防剧透前情回顾"
        case .report: "今年宅力报告"
        case .recommend: "按口味挑 3 部未看高分番"
        case .sourceDoctor: "排查片源与公开订阅"
        case .newTopic: "插入新话题分隔线"
        case .clearContext: "解除当前关联上下文"
        case .exportMarkdown: "复制本话题为 Markdown"
        }
    }

    var systemImage: String {
        switch self {
        case .recap: "clock.arrow.circlepath"
        case .report: "chart.bar.xaxis"
        case .recommend: "sparkles"
        case .sourceDoctor: "wrench.and.screwdriver"
        case .newTopic: "plus.bubble"
        case .clearContext: "link.badge.minus"
        case .exportMarkdown: "doc.richtext"
        }
    }

    static func matching(for input: String) -> [SharedAISlashCommand] {
        let trimmed = input.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("/"), !trimmed.contains(" ") else { return [] }
        if trimmed == "/" { return allCases }
        let query = trimmed.lowercased()
        return allCases.filter { cmd in
            cmd.rawValue.lowercased().hasPrefix(query) || cmd.subtitle.lowercased().contains(String(query.dropFirst()))
        }
    }
}

struct SharedAIComposerSuggestionsBar: View {
    @Bindable var model: AppModel
    @Binding var inputText: String
    let scheme: ColorScheme
    let reduceTransparency: Bool
    let onRunSlashCommand: (SharedAISlashCommand) -> Void
    let onSelectMentionSubject: (Subject) -> Void

    private var slashMatches: [SharedAISlashCommand] {
        SharedAISlashCommand.matching(for: inputText)
    }

    private var activeMentionQuery: String? {
        guard slashMatches.isEmpty else { return nil }
        guard let atIdx = inputText.lastIndex(of: "@") else { return nil }
        let after = String(inputText[inputText.index(after: atIdx)...])
        if after.contains(" ") || after.contains("\n") || after.count > 18 { return nil }
        return after
    }

    private var mentionSubjects: [Subject] {
        guard let query = activeMentionQuery else { return [] }
        var seen = Set<String>()
        var pool: [Subject] = []
        for entry in model.libraryEntries(filter: .watching, sort: .activity) + model.libraryEntries(filter: .all, sort: .activity) {
            if seen.insert(entry.subject.id).inserted {
                pool.append(entry.subject)
            }
            if pool.count >= 40 { break }
        }
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.isEmpty {
            return Array(pool.prefix(6))
        }
        let filtered = pool.filter {
            $0.title.localizedCaseInsensitiveContains(q) || $0.originalTitle.localizedCaseInsensitiveContains(q)
        }
        return Array(filtered.prefix(6))
    }

    var body: some View {
        if !slashMatches.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(slashMatches) { cmd in
                        Button {
                            onRunSlashCommand(cmd)
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: cmd.systemImage)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(SharedAITheme.accent)
                                Text(cmd.rawValue)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Text(cmd.subtitle)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(
                                SharedAITheme.surface(for: scheme),
                                in: Capsule()
                            )
                            .overlay {
                                Capsule().strokeBorder(SharedAITheme.hairline(for: scheme), lineWidth: 0.6)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("ai-slash-cmd-\(cmd.rawValue)")
                    }
                }
                .padding(.horizontal, 2)
            }
            .accessibilityIdentifier("ai-slash-command-bar")
        } else if !mentionSubjects.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(mentionSubjects) { subject in
                        Button {
                            stripTrailingMention()
                            onSelectMentionSubject(subject)
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "at")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(SharedAITheme.accent)
                                Text(subject.title)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(
                                SharedAITheme.surface(for: scheme),
                                in: Capsule()
                            )
                            .overlay {
                                Capsule().strokeBorder(SharedAITheme.hairline(for: scheme), lineWidth: 0.6)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 2)
            }
            .accessibilityIdentifier("ai-mention-bar")
        }
    }

    private func stripTrailingMention() {
        guard let atIdx = inputText.lastIndex(of: "@") else { return }
        inputText = String(inputText[..<atIdx]).trimmingCharacters(in: .whitespaces)
    }
}

struct SharedAIQuoteReplyBanner: View {
    let previewText: String
    let scheme: ColorScheme
    let onClear: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Capsule()
                .fill(SharedAITheme.accent)
                .frame(width: 3, height: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text("引用回复")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(SharedAITheme.accent)
                Text(previewText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Button(action: onClear) {
                Image(systemName: "xmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("取消引用")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(
            SharedAITheme.surface(for: scheme),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(SharedAITheme.hairline(for: scheme), lineWidth: 0.6)
        }
        .accessibilityIdentifier("ai-quote-reply-banner")
    }
}
#endif
