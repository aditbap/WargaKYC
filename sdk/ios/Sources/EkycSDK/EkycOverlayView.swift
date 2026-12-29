#if os(iOS)
import UIKit

/// Translucent framing overlay drawing either an ID-1 KTP rectangle (85.6:53.98)
/// or a portrait face oval during active liveness capture.
public final class EkycOverlayView: UIView {
    public enum Mode {
        case document
        case selfie
    }

    private var mode: Mode = .document
    private var ready: Bool = false

    public override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isAccessibilityElement = true
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        backgroundColor = .clear
        isOpaque = false
        isAccessibilityElement = true
    }

    public func setMode(_ mode: Mode) {
        self.mode = mode
        accessibilityLabel = mode == .document ? "KTP card framing guide" : "Face framing oval"
        setNeedsDisplay()
    }

    public func setQualityReady(_ ready: Bool) {
        self.ready = ready
        setNeedsDisplay()
    }

    public override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        ctx.clear(rect)

        let path = UIBezierPath(rect: rect)
        let cutout: UIBezierPath
        if mode == .document {
            let w = rect.width * 0.86
            let h = w / 1.585
            let frame = CGRect(x: (rect.width - w) / 2, y: (rect.height - h) / 2, width: w, height: h)
            cutout = UIBezierPath(roundedRect: frame, cornerRadius: 12)
        } else {
            let w = rect.width * 0.64
            let h = w * 1.28
            let frame = CGRect(x: (rect.width - w) / 2, y: (rect.height - h) / 2, width: w, height: h)
            cutout = UIBezierPath(ovalIn: frame)
        }
        path.append(cutout)
        path.usesEvenOddFillRule = true

        UIColor.black.withAlphaComponent(0.55).setFill()
        path.fill()

        (ready ? UIColor.systemGreen : UIColor.white).setStroke()
        cutout.lineWidth = 3
        cutout.stroke()
    }
}
#endif
