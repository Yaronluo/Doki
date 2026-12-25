#if canImport(UIKit)
import SwiftUI
import UIKit
import DokiCore

/// One bitmap and one continuous geometry/mask track; no page snapshots.
public struct DokiCoverHandoff: UIViewRepresentable {
    let subject: Subject
    let explicitWideURL: URL?
    let usesExplicitWideURL: Bool
    let returning: Bool
    let completion: () -> Void
    public init(
        subject: Subject,
        wideURL: URL? = nil,
        usesExplicitWideURL: Bool = false,
        returning: Bool,
        completion: @escaping () -> Void
    ) {
        self.subject = subject
        self.explicitWideURL = wideURL
        self.usesExplicitWideURL = usesExplicitWideURL
        self.returning = returning
        self.completion = completion
    }
    public func makeUIView(context: Context) -> CoverHandoffSurface {
        let sourceURL = usesExplicitWideURL ? explicitWideURL : subject.backdropURL
        let image = sourceURL.flatMap { url in
            ArtworkLoader.shared.cachedImage(at: url)
                ?? DokiArtworkView.cachedImage(at: url, pixelLimit: 780)
        }
            ?? subject.backdropAsset.flatMap { UIImage(named: $0) }
        return CoverHandoffSurface(image: image, returning: returning, completion: completion)
    }
    public func updateUIView(_ view: CoverHandoffSurface, context: Context) {}
    public static func dismantleUIView(_ view: CoverHandoffSurface, coordinator: ()) { view.cancel() }
}

public final class CoverHandoffSurface: UIView {
    private let artwork = UIImageView()
    private let leftMask = CAGradientLayer()
    private let bottomMask = CAGradientLayer()
    private let returning: Bool
    private let completion: () -> Void
    private var animator: UIViewPropertyAnimator?
    private var started = false
    init(image: UIImage?, returning: Bool, completion: @escaping () -> Void) {
        self.returning = returning; self.completion = completion
        super.init(frame: .zero)
        isUserInteractionEnabled = false; accessibilityElementsHidden = true
        artwork.image = image; artwork.contentMode = .scaleAspectFit
        artwork.layer.anchorPoint = .zero
        addSubview(artwork)
        leftMask.startPoint = CGPoint(x: 0, y: 0.5); leftMask.endPoint = CGPoint(x: 1, y: 0.5)
        leftMask.colors = [UIColor.clear.cgColor, UIColor.black.cgColor, UIColor.black.cgColor]
        bottomMask.colors = [UIColor.black.cgColor, UIColor.black.cgColor, UIColor.clear.cgColor]
        artwork.layer.mask = leftMask
        leftMask.mask = bottomMask
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    public override func layoutSubviews() {
        super.layoutSubviews()
        guard !started, bounds.width > 0, bounds.height > 0, window != nil else { return }
        started = true
        // Keep the layers in full-cover coordinates. Transform the whole layer,
        // including source feathering, so no hard rectangle edge is exposed.
        artwork.frame = bounds
        leftMask.frame = artwork.bounds; bottomMask.frame = artwork.bounds
        let small = CGAffineTransform(a: 0.66, b: 0, c: 0, d: 0.66, tx: bounds.width * 0.34, ty: 0)
        let sourceLeft: [NSNumber] = [0, NSNumber(value: 0.19 / 0.66), 1]
        let fullLeft: [NSNumber] = [0, 0, 1]
        let sourceBottom: [NSNumber] = [0, 0.72, 1]
        let fullBottom: [NSNumber] = [0, 0.72, 1]
        let sourceColors = [UIColor.black.cgColor, UIColor.black.cgColor, UIColor.clear.cgColor]
        let fullColors = [UIColor.black.cgColor, UIColor.black.cgColor, UIColor.black.withAlphaComponent(0.12).cgColor]
        bottomMask.colors = returning ? fullColors : sourceColors
        let edge = CABasicAnimation(keyPath: "colors")
        edge.fromValue = returning ? fullColors : sourceColors
        edge.toValue = returning ? sourceColors : fullColors
        edge.duration = 0.42
        edge.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        bottomMask.colors = returning ? sourceColors : fullColors
        bottomMask.add(edge, forKey: "cover-edge-alpha")
        artwork.transform = returning ? .identity : small
        CATransaction.begin(); CATransaction.setDisableActions(true)
        leftMask.locations = returning ? fullLeft : sourceLeft
        bottomMask.locations = returning ? fullBottom : sourceBottom
        CATransaction.commit()
        let duration = 0.42
        animate(leftMask, from: returning ? fullLeft : sourceLeft, to: returning ? sourceLeft : fullLeft, duration: duration)
        animate(bottomMask, from: returning ? fullBottom : sourceBottom, to: returning ? sourceBottom : fullBottom, duration: duration)
        let motion = UIViewPropertyAnimator(duration: duration, curve: .easeInOut) {
            self.artwork.transform = self.returning ? small : .identity
        }
        motion.addCompletion { [weak self] position in
            guard position == .end else { return }
            self?.completion()
        }
        animator = motion; motion.startAnimation()
    }
    private func animate(_ layer: CAGradientLayer, from: [NSNumber], to: [NSNumber], duration: TimeInterval) {
        let animation = CABasicAnimation(keyPath: "locations")
        animation.fromValue = from; animation.toValue = to; animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        CATransaction.begin(); CATransaction.setDisableActions(true); layer.locations = to; CATransaction.commit()
        layer.add(animation, forKey: "cover-feather")
    }
    func cancel() {
        animator?.stopAnimation(true); animator = nil
        leftMask.removeAllAnimations(); bottomMask.removeAllAnimations()
    }
}
#endif
