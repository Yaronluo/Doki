import UIKit

@MainActor
final class TVWallEdgeDisplayTarget: NSObject {
    weak var owner: TVWallController?
    init(owner: TVWallController) { self.owner = owner }
    @objc func tick(_ link: CADisplayLink) { owner?.advanceTrailingHold(link.timestamp) }
}

/// A small edge affordance, outside the poster grid and never a focus target.
@MainActor
final class TVWallEdgeIndicator: UIView {
    private let track = CAShapeLayer()
    private let ring = CAShapeLayer()
    private let arrow = UIImageView(image: UIImage(systemName: "arrow.right"))
    private let caption = UILabel()
    var reduceMotion = false
    override var canBecomeFocused: Bool { false }
    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        accessibilityLabel = "按住右键查看全部"
        for layer in [track, ring] {
            layer.fillColor = UIColor.clear.cgColor; layer.lineWidth = 3; layer.lineCap = .round
            self.layer.addSublayer(layer)
        }
        ring.strokeEnd = 0
        arrow.contentMode = .scaleAspectFit
        caption.text = "查看全部"; caption.font = .systemFont(ofSize: 23, weight: .medium); caption.textAlignment = .center
        addSubview(arrow); addSubview(caption)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func layoutSubviews() {
        super.layoutSubviews()
        let path = UIBezierPath(arcCenter: CGPoint(x: bounds.midX, y: 34), radius: 25, startAngle: -.pi / 2, endAngle: .pi * 1.5, clockwise: true).cgPath
        track.frame = bounds; ring.frame = bounds; track.path = path; ring.path = path
        arrow.frame = CGRect(x: bounds.midX - 12, y: 22, width: 24, height: 24)
        caption.frame = CGRect(x: 0, y: 72, width: bounds.width, height: 24)
    }
    func updateColors() {
        track.strokeColor = UIColor.label.resolvedColor(with: traitCollection).withAlphaComponent(0.22).cgColor
        ring.strokeColor = UIColor.label.resolvedColor(with: traitCollection).cgColor
        arrow.tintColor = .label; caption.textColor = .secondaryLabel
    }
    func setProgress(_ value: Double) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        ring.strokeEnd = value
        CATransaction.commit()
        if !reduceMotion { arrow.transform = CGAffineTransform(translationX: value * 4, y: 0) }
        accessibilityValue = "\(Int(value * 100))%"
    }
    func reset(animated: Bool) {
        let old = ring.presentation()?.strokeEnd ?? ring.strokeEnd
        let arrowTransform = arrow.transform
        ring.removeAllAnimations()
        setProgress(0)
        isAccessibilityElement = false
        transform = .identity; alpha = 1
        if animated, old > 0 {
            let reset = CABasicAnimation(keyPath: "strokeEnd")
            reset.fromValue = old; reset.toValue = 0; reset.duration = 0.18
            reset.timingFunction = CAMediaTimingFunction(name: .easeOut)
            ring.add(reset, forKey: "release")
            arrow.transform = arrowTransform
            UIView.animate(withDuration: 0.3, delay: 0, usingSpringWithDamping: 0.65, initialSpringVelocity: 0, options: [.beginFromCurrentState]) {
                self.arrow.transform = .identity
            }
        }
    }
}
