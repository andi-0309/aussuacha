import AppKit
import SwiftUI

/// Top-left coordinates throughout. Only the view's layer frames use the
/// native bottom-left origin. At 1:1, one source pixel occupies one backing
/// pixel, even after moving a window between different displays.
struct DetailGeometry {
    let area: CGSize
    let scale: CGFloat
    let picture: CGRect
    let visible: CGRect
    let map: CGRect

    init(area: CGSize, pixels: CGSize, scale: CGFloat, zoom: CGFloat, center: CGPoint, showsNavigator: Bool = true) {
        self.area = area
        self.scale = scale
        let image = CGSize(width: pixels.width * zoom / scale, height: pixels.height * zoom / scale)
        func aligned(_ value: CGFloat) -> CGFloat { (value * scale).rounded() / scale }
        func origin(_ side: CGFloat, _ length: CGFloat, _ fraction: CGFloat) -> CGFloat {
            if length <= side { return aligned((side - length) / 2) }
            return min(0, max(side - length, aligned(side / 2 - fraction * length)))
        }
        let rect = CGRect(
            x: origin(area.width, image.width, center.x),
            y: origin(area.height, image.height, center.y),
            width: image.width, height: image.height)
        picture = rect
        let section = rect.intersection(CGRect(origin: .zero, size: area))
        visible = CGRect(
            x: (section.minX - rect.minX) / image.width,
            y: (section.minY - rect.minY) / image.height,
            width: section.width / image.width, height: section.height / image.height)
        let margin: CGFloat = area.width < 400 ? 9 : 15
        let w = min(158, max(84, area.width * 0.21), area.width * 0.45)
        let h = min(114, max(68, area.height * 0.24), area.height * 0.44)
        let fit = min(w / pixels.width, h / pixels.height)
        let mw = aligned(pixels.width * fit)
        let mh = aligned(pixels.height * fit)
        if !showsNavigator || mw < 18 || mh < 18 || (image.width <= area.width && image.height <= area.height) {
            map = .zero
        } else {
            map = CGRect(x: aligned(area.width - margin - mw), y: margin, width: mw, height: mh)
        }
    }

    var effectiveCenter: CGPoint { CGPoint(x: visible.midX, y: visible.midY) }

    var marker: CGRect {
        CGRect(
            x: map.width * visible.minX, y: map.height * visible.minY,
            width: map.width * visible.width, height: map.height * visible.height)
    }

    func pointOnMap(_ point: CGPoint) -> CGPoint {
        CGPoint(x: (point.x - map.minX) / map.width, y: (point.y - map.minY) / map.height)
    }

    func panning(dx: CGFloat, dy: CGFloat) -> CGPoint {
        CGPoint(x: visible.midX - dx / picture.width, y: visible.midY - dy / picture.height)
    }

    func magnifying(around point: CGPoint, ratio: CGFloat) -> CGPoint {
        let factor = 1 - 1 / ratio
        return CGPoint(
            x: (area.width / 2 - picture.minX + (point.x - area.width / 2) * factor) / picture.width,
            y: (area.height / 2 - picture.minY + (point.y - area.height / 2) * factor) / picture.height)
    }
}

struct DetailViewport: NSViewRepresentable {
    let image: CGImage
    let zoom: CGFloat
    let center: CGPoint
    let onPan: (CGPoint) -> Void
    let onZoom: (CGFloat) -> Void
    let onExit: () -> Void
    var showsNavigator = true
    var readOnly = false

    func makeNSView(context: Context) -> Canvas { Canvas(self) }

    func updateNSView(_ canvas: Canvas, context: Context) {
        canvas.update(self)
    }

    final class Canvas: NSView {
        private let host = CALayer()
        private let photograph = CALayer()
        private let overview = CALayer()
        private let shade = CAShapeLayer()
        private let edge = CAShapeLayer()
        private let outline = CAShapeLayer()
        private var value: DetailViewport
        private var zoom: CGFloat
        private var center: CGPoint
        private var geometry: DetailGeometry?
        private var gesture: (point: CGPoint, start: DetailGeometry, inMap: Bool, moved: Bool)?

        init(_ value: DetailViewport) {
            self.value = value
            zoom = value.zoom
            center = value.center
            super.init(frame: .zero)
            setAccessibilityElement(true)
            setAccessibilityRole(.image)
            setAccessibilityLabel("Detail view")
            // Layer hosting keeps the image texture alive across drag updates.
            // No full-resolution bitmap is redrawn for each wheel tick.
            host.masksToBounds = true
            layer = host
            wantsLayer = true
            photograph.magnificationFilter = .nearest
            photograph.contentsGravity = .resize
            host.addSublayer(photograph)
            host.addSublayer(overview)
            overview.minificationFilter = .trilinear
            overview.borderColor = NSColor.white.withAlphaComponent(0.84).cgColor
            overview.borderWidth = 1
            overview.shadowColor = NSColor.black.cgColor
            overview.shadowRadius = 5
            overview.shadowOpacity = 0.62
            overview.shadowOffset = CGSize(width: 0, height: -2)
            shade.fillRule = .evenOdd
            shade.fillColor = NSColor.black.withAlphaComponent(0.39).cgColor
            overview.addSublayer(shade)
            for stroke in [edge, outline] {
                stroke.fillColor = nil
                overview.addSublayer(stroke)
            }
            edge.strokeColor = NSColor.black.withAlphaComponent(0.6).cgColor
            edge.lineWidth = 3
            outline.strokeColor = NSColor.white.cgColor
            outline.lineWidth = 1.5
            photograph.contents = value.image
            overview.contents = value.image
        }

        required init?(coder: NSCoder) { nil }

        func update(_ input: DetailViewport) {
            if input.readOnly != value.readOnly || input.showsNavigator != value.showsNavigator {
                gesture = nil
                geometry = nil
            }
            if input.image !== value.image {
                gesture = nil
                // Prevent a crossfade from the previous photo during review.
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                photograph.contents = input.image
                overview.contents = input.image
                CATransaction.commit()
            }
            value = input
            center = input.center
            zoom = input.zoom
            positionLayers()
        }

        override func layout() {
            super.layout()
            positionLayers()
        }

        override func viewDidChangeBackingProperties() {
            super.viewDidChangeBackingProperties()
            positionLayers()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            positionLayers()
        }

        private func metrics(_ position: CGPoint) -> DetailGeometry {
            DetailGeometry(
                area: bounds.size,
                pixels: CGSize(width: value.image.width, height: value.image.height),
                scale: window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 1,
                zoom: max(0.001, zoom), center: position, showsNavigator: value.showsNavigator)
        }

        private func flipped(_ rect: CGRect, in height: CGFloat) -> CGRect {
            CGRect(x: rect.minX, y: height - rect.maxY, width: rect.width, height: rect.height)
        }

        private func positionLayers() {
            guard bounds.width >= 1, bounds.height >= 1 else { return }
            let g = metrics(center)
            let changedMap = g.map != geometry?.map
            if g.picture == geometry?.picture && g.area == geometry?.area && !changedMap
                && g.scale == geometry?.scale
            {
                return
            }
            geometry = g
            let x = Int((g.effectiveCenter.x * 100).rounded())
            let y = Int((g.effectiveCenter.y * 100).rounded())
            setAccessibilityValue(
                "\(Int((zoom * 100).rounded()))% · Center \(x)%, \(y)%" + (g.map.isEmpty ? "" : " · Navigator"))
            if changedMap { window?.invalidateCursorRects(for: self) }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            photograph.frame = flipped(g.picture, in: bounds.height)
            overview.isHidden = g.map.isEmpty
            guard !g.map.isEmpty else { return }
            overview.frame = flipped(g.map, in: bounds.height)
            overview.shadowPath = CGPath(rect: overview.bounds, transform: nil)
            for layer in [shade, edge, outline] {
                layer.frame = overview.bounds
                layer.contentsScale = g.scale
            }
            let marker = flipped(g.marker, in: g.map.height)
            let aperture = CGMutablePath()
            aperture.addRect(overview.bounds)
            aperture.addRect(marker)
            shade.path = aperture
            let border = CGPath(rect: marker, transform: nil)
            edge.path = border
            outline.path = border
        }

        override func resetCursorRects() {
            guard !value.readOnly else { return }
            addCursorRect(bounds, cursor: .openHand)
            if let g = geometry, !g.map.isEmpty {
                addCursorRect(flipped(g.map, in: bounds.height), cursor: .crosshair)
            }
        }

        private func location(_ event: NSEvent) -> CGPoint {
            let p = convert(event.locationInWindow, from: nil)
            return CGPoint(x: p.x, y: bounds.height - p.y)
        }

        private func move(to requested: CGPoint) {
            center = metrics(requested).effectiveCenter
            positionLayers()
            value.onPan(center)
        }

        override func mouseDown(with event: NSEvent) {
            guard !value.readOnly else { return }
            guard let g = geometry else { return }
            let p = location(event)
            gesture = (p, g, g.map.contains(p), false)
        }

        override func mouseDragged(with event: NSEvent) {
            guard let drag = gesture else { return }
            let p = location(event)
            let dx = p.x - drag.point.x
            let dy = p.y - drag.point.y
            guard drag.moved || hypot(dx, dy) > 2 else { return }
            gesture?.moved = true
            let g = drag.start
            if drag.inMap {
                let box = g.marker.offsetBy(dx: g.map.minX, dy: g.map.minY)
                if box.contains(drag.point) {
                    move(
                        to: CGPoint(x: g.visible.midX + dx / g.map.width, y: g.visible.midY + dy / g.map.height)
                    )
                } else {
                    move(to: g.pointOnMap(p))
                }
            } else {
                NSCursor.closedHand.set()
                move(to: g.panning(dx: dx, dy: dy))
            }
        }

        override func mouseUp(with event: NSEvent) {
            guard let drag = gesture else { return }
            gesture = nil
            let p = location(event)
            if drag.moved {
                window?.invalidateCursorRects(for: self)
            } else if drag.inMap {
                move(to: drag.start.pointOnMap(p))
            } else if drag.start.picture.contains(p) {
                value.onExit()
            }
        }

        override func scrollWheel(with event: NSEvent) {
            guard !value.readOnly else { return }
            guard let g = geometry, event.scrollingDeltaX != 0 || event.scrollingDeltaY != 0 else { return }
            let multiplier: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 24
            move(to: g.panning(dx: event.scrollingDeltaX * multiplier, dy: event.scrollingDeltaY * multiplier))
        }

        override func magnify(with event: NSEvent) {
            guard !value.readOnly else { return }
            guard let g = geometry, event.magnification != 0 else { return }
            let next = min(8, max(0.25, zoom * (1 + event.magnification)))
            guard next != zoom, zoom > 0 else { return }
            let anchor = g.magnifying(around: location(event), ratio: next / zoom)
            zoom = next
            value.onZoom(next)
            move(to: anchor)
        }
    }
}

func runDetailTests(_ directory: URL) throws {
    struct GeometryFailure: Error {}
    let size = CGSize(width: 1200, height: 800)
    func geometry(_ anchor: CGPoint, zoom: CGFloat = 1, scale: CGFloat = 2) -> DetailGeometry {
        DetailGeometry(
            area: size, pixels: CGSize(width: 6000, height: 4000), scale: scale, zoom: zoom, center: anchor)
    }
    let middle = CGPoint(x: 0.5, y: 0.5)
    let retina = geometry(middle)
    let edge = geometry(CGPoint(x: -1, y: 2))
    let small = geometry(middle, zoom: 0.25)
    let point = CGPoint(x: 900, y: 200)
    let zoomed = geometry(retina.magnifying(around: point, ratio: 2), zoom: 2)
    guard retina.picture.width == 3000, retina.visible.width == 0.4,
        geometry(middle, scale: 1).picture.width == 6000,
        edge.picture.minX == 0, edge.picture.maxY == size.height,
        small.map.isEmpty, small.picture.midX == 600, small.picture.midY == 400,
        retina.pointOnMap(CGPoint(x: retina.map.midX, y: retina.map.midY)) == middle,
        abs(zoomed.picture.minX - point.x - 2 * (retina.picture.minX - point.x)) < 0.001,
        abs(zoomed.picture.minY - point.y - 2 * (retina.picture.minY - point.y)) < 0.001,
        geometry(retina.panning(dx: 30, dy: -45)).picture.origin == CGPoint(x: -870, y: -645)
    else { throw GeometryFailure() }
}
