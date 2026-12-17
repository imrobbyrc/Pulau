import AppKit
import ObjectiveC
import SwiftUI

struct PrivateGlassBackdrop: NSViewRepresentable {
    var topRadius: CGFloat = 20
    var bottomRadius: CGFloat = 34

    func makeNSView(context: Context) -> PrivateGlassContainer {
        PrivateGlassContainer(topRadius: topRadius, bottomRadius: bottomRadius)
    }
    func updateNSView(_ view: PrivateGlassContainer, context: Context) {
        view.updateRadii(top: topRadius, bottom: bottomRadius)
    }
}

final class PrivateGlassContainer: NSView {
    override var isFlipped: Bool { true }
    private var glassView: NSView!
    private var blackOverlay: PrivateGlassBlackOverlay!
    private var previousSize = NSSize.zero
    private var topRadius: CGFloat
    private var bottomRadius: CGFloat
    override convenience init(frame frameRect: NSRect) {
        self.init(topRadius: 20, bottomRadius: 34, frame: frameRect)
    }

    init(topRadius: CGFloat, bottomRadius: CGFloat, frame frameRect: NSRect = .zero) {
        self.topRadius = topRadius
        self.bottomRadius = bottomRadius
        super.init(frame: frameRect)
        wantsLayer = true
        let version = ProcessInfo.processInfo.operatingSystemVersion
        if Self.supportsPrivateGlass(version),
           let glass = Self.makePrivateGlass() {
            glassView = glass
            addSubview(glass)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak glass] in
                if let glass { Self.reduceHighlight(glass) }
            }
        } else {
            let fallback = NSView()
            fallback.wantsLayer = true
            fallback.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.92).cgColor
            glassView = fallback
            addSubview(fallback)
        }
        blackOverlay = PrivateGlassBlackOverlay()
        blackOverlay.wantsLayer = true
        addSubview(blackOverlay)
    }

    required init?(coder: NSCoder) { nil }

    static func supportsPrivateGlass(_ version: OperatingSystemVersion) -> Bool {
        version.majorVersion >= 27
    }

    private static func makePrivateGlass() -> NSGlassEffectView? {
        let glass = NSGlassEffectView()
        let variant = NSSelectorFromString("set_variant:")
        let path = NSSelectorFromString("_setPath:")
        guard glass.responds(to: variant), glass.responds(to: path),
              let method = class_getInstanceMethod(NSGlassEffectView.self, path),
              let encoding = method_getTypeEncoding(method),
              String(cString: encoding) == "v24@0:8r^{CGPath=}16" else { return nil }
        glass.style = .regular
        glass.setValue(11, forKey: "_variant")
        glass.wantsLayer = true
        return glass
    }

    override func layout() {
        super.layout()
        guard bounds.size != previousSize, bounds.width > 40, bounds.height > 0 else { return }
        previousSize = bounds.size
        glassView.frame = bounds
        blackOverlay.frame = bounds
        let shape = Self.surfacePath(topRadius: topRadius, bottomRadius: bottomRadius, in: bounds)
        blackOverlay.shape = shape
        blackOverlay.needsDisplay = true
        applyGlassPath()
    }

    func updateRadii(top: CGFloat, bottom: CGFloat) {
        guard topRadius != top || bottomRadius != bottom else { return }
        topRadius = top
        bottomRadius = bottom
        applyGlassPath()
    }

    private func currentGlassPath() -> CGPath {
        Self.surfacePath(topRadius: topRadius, bottomRadius: bottomRadius, in: bounds)
    }

    private static func surfacePath(topRadius: CGFloat, bottomRadius: CGFloat, in rect: CGRect) -> CGPath {
        NotchSurfaceShape(topRadius: topRadius, bottomRadius: bottomRadius).path(in: rect).cgPath
    }

    private func applyGlassPath() {
        let shape = currentGlassPath()
        if let glass = glassView as? NSGlassEffectView {
            let selector = NSSelectorFromString("_setPath:")
            if let method = class_getInstanceMethod(NSGlassEffectView.self, selector),
               let encoding = method_getTypeEncoding(method),
               String(cString: encoding) == "v24@0:8r^{CGPath=}16" {
                var flip = CGAffineTransform(translationX: 0, y: bounds.height).scaledBy(x: 1, y: -1)
                if let path = shape.copy(using: &flip) {
                    typealias Setter = @convention(c) (AnyObject, Selector, CGPath) -> Void
                    let setter = unsafeBitCast(method_getImplementation(method), to: Setter.self)
                    setter(glass, selector, path)
                }
            }
        } else {
            let mask = CAShapeLayer()
            mask.frame = bounds
            mask.path = shape
            glassView.wantsLayer = true
            glassView.layer?.mask = mask
        }
    }

    private static func reduceHighlight(_ glass: NSView) {
        guard let root = glass.layer else { return }
        func visit(_ layer: CALayer) {
            if layer.responds(to: NSSelectorFromString("effect")),
               layer.responds(to: NSSelectorFromString("setEffect:")),
               let effect = layer.value(forKey: "effect") as? NSObject,
               NSStringFromClass(type(of: effect)) == "CASDFKeyFillHighlightEffect",
               effect.responds(to: NSSelectorFromString("setKeyAmount:")),
               effect.responds(to: NSSelectorFromString("setFillAmount:")),
               let copy = effect.copy() as? NSObject {
                copy.setValue(0.13, forKey: "keyAmount")
                copy.setValue(0.13, forKey: "fillAmount")
                layer.setValue(copy, forKey: "effect")
            }
            layer.sublayers?.forEach(visit)
        }
        visit(root)
    }
}

final class PrivateGlassBlackOverlay: NSView {
    override var isFlipped: Bool { true }
    var shape: CGPath?

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext, let shape else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.addPath(shape)
        context.clip()
        context.setFillColor(NSColor.black.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: bounds.width, height: 30))
        let colors = [1.0, 0.8, 0.5, 0.2, 0.0].map { NSColor.black.withAlphaComponent($0).cgColor } as CFArray
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.25, 0.5, 0.75, 1]) {
            context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: 30), end: CGPoint(x: 0, y: 30 + bounds.height * 140 / 160), options: [])
        }
    }
}
