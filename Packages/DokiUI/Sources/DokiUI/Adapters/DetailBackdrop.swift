import SwiftUI
#if canImport(UIKit)
import UIKit
import CoreImage

struct DetailBackdrop: UIViewRepresentable {
    let image: UIImage
    let contentVisible: Bool
    let reduceMotion: Bool
    let reduceTransparency: Bool
    let floor: Color
    func makeUIView(context: Context) -> DetailBackdropSurface { DetailBackdropSurface() }
    func updateUIView(_ view: DetailBackdropSurface, context: Context) {
        view.update(image: image, contentVisible: contentVisible, reduceMotion: reduceMotion,
                    reduceTransparency: reduceTransparency, floor: UIColor(floor))
    }
    static func dismantleUIView(_ view: DetailBackdropSurface, coordinator: ()) { view.cancel() }
}

private final class DetailBackdropBlurStore: @unchecked Sendable {
    static let shared = DetailBackdropBlurStore()
    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private let lock = NSLock()
    private var entries: [String: CGImage] = [:]
    private var order: [String] = []
    private let maxCount = 12

    func cached(forKey key: String) -> CGImage? {
        lock.withLock { entries[key] }
    }

    func render(cgSource: CGImage, size: CGSize, floorCG: CGColor, key: String) -> CGImage? {
        if let hit = cached(forKey: key) { return hit }
        let width = max(1, Int(size.width))
        let height = max(1, Int(size.height))
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return nil }
        ctx.setFillColor(floorCG)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let imgW = CGFloat(cgSource.width)
        let imgH = CGFloat(cgSource.height)
        guard imgW > 0, imgH > 0 else { return nil }
        let scale = min(CGFloat(width) / imgW, CGFloat(height) / imgH)
        let fittedW = imgW * scale
        let fittedH = imgH * scale
        let drawRect = CGRect(
            x: (CGFloat(width) - fittedW) / 2,
            y: (CGFloat(height) - fittedH) / 2,
            width: fittedW,
            height: fittedH
        )
        ctx.interpolationQuality = .medium
        ctx.draw(cgSource, in: drawRect)
        guard let canvasCG = ctx.makeImage() else { return nil }
        let input = CIImage(cgImage: canvasCG)
        let filtered = input
            .clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 12])
            .cropped(to: input.extent)
        guard let output = ciContext.createCGImage(filtered, from: input.extent) else { return nil }
        lock.withLock {
            entries[key] = output
            order.removeAll { $0 == key }
            order.append(key)
            if order.count > maxCount {
                let evicted = order.removeFirst()
                entries.removeValue(forKey: evicted)
            }
        }
        return output
    }
}

final class DetailBackdropSurface: UIView {
    private let blurred = UIImageView()
    private let blurTint = UIView()
    private let sharp = UIImageView()
    private let feather = CAGradientLayer()
    private var image: UIImage?
    private var preparedSize = CGSize.zero
    private var blurTask: Task<Void, Never>?
    private var animator: UIViewPropertyAnimator?
    private var target: CGFloat?
    private var contentVisible = false
    private var reduceMotion = false
    private var reduceTransparency = false
    private var floor = UIColor.clear
    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false; clipsToBounds = true
        addSubview(blurred); addSubview(blurTint); addSubview(sharp)
        sharp.contentMode = .scaleAspectFit
        feather.colors = [UIColor.black.cgColor, UIColor.black.cgColor, UIColor.black.withAlphaComponent(0.12).cgColor]
        feather.locations = [0, 0.72, 1]
        sharp.layer.mask = feather
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func update(image: UIImage, contentVisible: Bool, reduceMotion: Bool, reduceTransparency: Bool, floor: UIColor) {
        if self.image !== image || self.floor != floor {
            self.image = image; self.floor = floor; preparedSize = .zero
            blurTask?.cancel()
            blurTask = nil
            sharp.image = image
            backgroundColor = floor
        }
        self.contentVisible = contentVisible; self.reduceMotion = reduceMotion
        self.reduceTransparency = reduceTransparency
        // Light-mode reading uses dark text. Lift only the blurred copy of a
        // dark photograph; the sharp cover must retain its original colours.
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        floor.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        blurTint.backgroundColor = floor.withAlphaComponent(red + green + blue > 1.5 ? 0.68 : 0)
        setNeedsLayout()
        transition()
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        blurred.frame = bounds; blurTint.frame = bounds; sharp.frame = bounds
        CATransaction.begin(); CATransaction.setDisableActions(true); feather.frame = bounds; CATransaction.commit()
        guard bounds.width > 0, bounds.height > 0, let image else { return }
        if preparedSize != bounds.size {
            let aspectBucket = Int((bounds.height / bounds.width * 100).rounded())
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            floor.getRed(&r, green: &g, blue: &b, alpha: &a)
            let floorKey = "\(Int(r * 255))-\(Int(g * 255))-\(Int(b * 255))"
            let cacheKey = "\(ObjectIdentifier(image).hashValue)|\(aspectBucket)|\(floorKey)"
            if let cached = DetailBackdropBlurStore.shared.cached(forKey: cacheKey) {
                blurred.image = UIImage(cgImage: cached)
                sharp.image = image
                preparedSize = bounds.size
            } else if !reduceTransparency, let cgSource = image.cgImage {
                let targetBounds = bounds.size
                let targetSize = CGSize(width: 480, height: max(1, (480 * targetBounds.height / targetBounds.width).rounded()))
                let floorCG = floor.cgColor
                let sourceImage = image
                preparedSize = targetBounds
                blurTask?.cancel()
                blurTask = Task.detached(priority: .userInitiated) { [weak self] in
                    let rendered = DetailBackdropBlurStore.shared.render(
                        cgSource: cgSource,
                        size: targetSize,
                        floorCG: floorCG,
                        key: cacheKey
                    )
                    guard !Task.isCancelled, let rendered else { return }
                    await MainActor.run { [weak self] in
                        guard let self, self.image === sourceImage else { return }
                        self.blurred.image = UIImage(cgImage: rendered)
                        self.sharp.image = sourceImage
                        self.transition()
                    }
                }
            } else {
                sharp.image = image
                preparedSize = bounds.size
            }
        }
        transition()
    }
    private func transition() {
        guard blurred.image != nil || sharp.image != nil else { return }
        blurred.isHidden = reduceTransparency
        blurTint.isHidden = reduceTransparency
        backgroundColor = (reduceTransparency || blurred.image == nil) ? floor : .clear
        let next: CGFloat = contentVisible ? 0 : 1
        guard target != next || (reduceMotion && animator != nil) else { return }
        let current = sharp.layer.presentation()?.opacity ?? Float(sharp.alpha)
        cancelAnimator()
        sharp.alpha = CGFloat(current)
        let initial = target == nil
        target = next
        if initial || reduceMotion || window == nil { sharp.alpha = next; return }
        let animation = UIViewPropertyAnimator(duration: next == 0 ? 0.45 : 0.34, curve: .easeInOut) { self.sharp.alpha = next }
        animator = animation
        animation.startAnimation()
    }
    private func cancelAnimator() { animator?.stopAnimation(true); animator = nil }
    func cancel() {
        blurTask?.cancel()
        blurTask = nil
        cancelAnimator()
    }
}
#else
struct DetailBackdrop: View {
    let image: PlatformImage
    let contentVisible: Bool
    let reduceMotion: Bool
    let reduceTransparency: Bool
    let floor: Color

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                floor
                if !reduceTransparency {
                    Image(platformImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .blur(radius: 32, opaque: true)
                    floor.opacity(0.38)
                }
                if !contentVisible {
                    Image(platformImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .mask(
                            LinearGradient(
                                stops: [
                                    .init(color: .black, location: 0),
                                    .init(color: .black, location: 0.72),
                                    .init(color: .black.opacity(0.12), location: 1)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                }
            }
            .clipped()
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.38), value: contentVisible)
        }
    }
}
#endif
