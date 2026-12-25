import SwiftUI
#if canImport(UIKit)
import UIKit

/// Changing SwiftUI identities on both image layers fades both away at once.
/// Keep this surface alive and dissolve a prepared bitmap over the visible
/// presentation, including when another remote command interrupts the dissolve.
struct PreparedBackdropImage: UIViewRepresentable {
    let image: UIImage
    let fit: Bool
    let active: Bool
    let animated: Bool
    let direction: CGFloat
    func makeUIView(context: Context) -> BackdropImageSurface { BackdropImageSurface() }
    func updateUIView(_ view: BackdropImageSurface, context: Context) {
        view.present(image, fit: fit, active: active, animated: animated, direction: direction)
    }
    static func dismantleUIView(_ view: BackdropImageSurface, coordinator: ()) { view.cancelTransition() }
}

final class BackdropImageSurface: UIView {
    private let picture = UIImageView()
    private var outgoing: UIView?
    private var animator: UIViewPropertyAnimator?
    private var revision = 0
    private var wasActive = false
    override init(frame: CGRect) { super.init(frame: frame); setup() }
    required init?(coder: NSCoder) { super.init(coder: coder); setup() }
    private func setup() {
        isUserInteractionEnabled = false; clipsToBounds = true
        picture.clipsToBounds = true
        addSubview(picture)
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        picture.bounds = CGRect(origin: .zero, size: bounds.size)
        picture.center = CGPoint(x: bounds.midX, y: bounds.midY)
        outgoing?.frame = bounds
    }
    func present(_ image: UIImage, fit: Bool, active: Bool, animated: Bool, direction: CGFloat) {
        let canAnimate = animated && active && wasActive && window != nil && !bounds.isEmpty && picture.image != nil
        wasActive = active
        picture.contentMode = fit ? .scaleAspectFit : .scaleAspectFill
        guard picture.image !== image else {
            if !animated { cancelTransition() }
            return
        }
        // Capture before stopping the old animation so rapid reversals continue
        // from the actual blended frame, not its old model-layer endpoint.
        let previous = canAnimate ? snapshotView(afterScreenUpdates: false) : nil
        cancelTransition()
        picture.image = image
        guard let previous else { return }
        outgoing = previous; previous.frame = bounds
        insertSubview(previous, belowSubview: picture)
        picture.alpha = 0
        picture.transform = CGAffineTransform(translationX: direction, y: 0)
        let current = revision
        let motion = UIViewPropertyAnimator(duration: 0.35, curve: .easeInOut) { [weak self] in
            self?.picture.alpha = 1
            self?.picture.transform = .identity
        }
        motion.addCompletion { [weak self, weak previous] _ in
            guard let self, self.revision == current else { return }
            previous?.removeFromSuperview(); self.outgoing = nil; self.animator = nil
        }
        animator = motion; motion.startAnimation()
    }
    func cancelTransition() {
        revision += 1
        animator?.stopAnimation(true); animator = nil
        outgoing?.removeFromSuperview(); outgoing = nil
        picture.alpha = 1; picture.transform = .identity
    }
}
#else
struct PreparedBackdropImage: View {
    let image: PlatformImage
    let fit: Bool
    let active: Bool
    let animated: Bool
    let direction: CGFloat

    var body: some View {
        Image(platformImage: image)
            .resizable()
            .aspectRatio(contentMode: fit ? .fit : .fill)
            .opacity(active ? 1 : 0)
            .animation(animated ? .easeInOut(duration: 0.35) : nil, value: image)
    }
}
#endif
