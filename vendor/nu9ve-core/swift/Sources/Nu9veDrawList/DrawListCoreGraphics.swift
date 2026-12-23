import CoreGraphics

extension DrawList {
    /// Paints the list with CoreGraphics, for images, widgets and small sizes.
    ///
    /// The space of `context` is the one of the list: origin at the top left, `y` down and one unit per output pixel.
    /// It is what a view's `draw(_:)` gives on iOS after undoing the screen's scale. The state of `context` is kept.
    public func draw(in context: CGContext) {
        context.saveGState()
        context.setLineWidth(1)
        context.setLineCap(.butt)
        context.setLineJoin(.miter)
        context.setMiterLimit(10)
        context.setLineDash(phase: 0, lengths: [])
        context.setAlpha(1)
        context.setBlendMode(.normal)
        values.withUnsafeBufferPointer { values in
            var player = CoreGraphicsPlayer(values: values, context: context)
            player.paths.reserveCapacity(pathCount)
            player.gradients.reserveCapacity(gradientCount)
            player.play()
        }
        context.restoreGState()
    }

    /// The list on a transparent image, in sRGB. Nil if there is no memory for it, or no size.
    public func image(width: Int, height: Int) -> CGImage? {
        guard width > 0, height > 0, let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: sRGB,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        draw(in: context)
        return context.makeImage()
    }
}

private let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

private struct CoreGraphicsPlayer {
    let values: UnsafeBufferPointer<Float>
    let context: CGContext
    var paths: [CGPath] = []
    var gradients: [Gradient] = []
    var state = State()

    /// What this keeps besides the state of the context.
    struct State {
        var matrix = CGAffineTransform.identity
        var width: CGFloat = 1
        var phase: CGFloat = 0
        var dashes: [CGFloat] = []
    }

    struct Gradient {
        let colors: CGGradient
        let radial: Bool
        /// Nothing to paint: two equal points, or two equal circles.
        let empty: Bool
        let start: CGPoint
        let end: CGPoint
        let startRadius: CGFloat
        let endRadius: CGFloat
    }

    // The list was checked: codes, counts and numbers are good.
    mutating func play() {
        var saved: [State] = []
        var i = 0
        while let order = Order(rawValue: Int(values[i])), order != .end {
            func number(_ k: Int) -> CGFloat { CGFloat(values[i + k]) }
            func index(_ k: Int) -> Int { Int(values[i + k]) }
            var size = order.size
            if let (at, each, head) = order.count { size = head + each * index(at) }
            switch order {
            case .end: return
            case .save:
                context.saveGState()
                saved.append(state)
            case .restore:
                context.restoreGState()
                state = saved.removeLast()
            case .clip:
                let path = paths[index(1)]
                if path.isEmpty {
                    context.clip(to: .zero)
                } else {
                    context.beginPath()
                    context.addPath(path)
                    context.clip(using: rule(index(2)))
                }
            case .transform:
                let next = CGAffineTransform(a: number(1), b: number(2), c: number(3), d: number(4), tx: number(5), ty: number(6))
                context.concatenate(next.concatenating(state.matrix.inverted()))
                state.matrix = next
            case .path:
                paths.append(CGPath.path(values, from: i + 2, to: i + size))
            case .linear, .radial:
                gradients.append(gradient(order, at: i, stops: index(order == .linear ? 5 : 7)))
            case .fill:
                context.setFillColor(color(values[i + 2], values[i + 3]))
                context.beginPath()
                context.addPath(paths[index(1)])
                context.fillPath(using: rule(index(4)))
            case .fillGradient:
                shade(gradients[index(2)]) {
                    context.addPath(paths[index(1)])
                    context.clip(using: rule(index(3)))
                }
            case .stroke:
                context.setStrokeColor(color(values[i + 2], values[i + 3]))
                stroke(paths[index(1)]) { context.strokePath() }
            case .strokeGradient:
                shade(gradients[index(2)]) {
                    stroke(paths[index(1)]) {
                        context.replacePathWithStrokedPath()
                        context.clip()
                    }
                }
            case .line:
                state.width = number(1)
                context.setLineWidth(state.width)
                context.setLineCap(CGLineCap(rawValue: Int32(index(2))) ?? .butt)
                context.setLineJoin(CGLineJoin(rawValue: Int32(index(3))) ?? .miter)
                context.setMiterLimit(number(4))
            case .dash:
                state.phase = number(1)
                state.dashes = (3..<max(3, size)).map(number)
            case .alpha:
                context.setAlpha(number(1))
            }
            i += size
        }
    }

    /// Leaves the line as the current path and its width set, for `paint` to use both.
    private func stroke(_ path: CGPath, paint: () -> Void) {
        context.beginPath()
        if state.dashes.isEmpty {
            context.addPath(path)
            return paint()
        }
        // CoreGraphics measures dashes with a fixed error, which shows where a unit is many pixels: it cuts them at the
        // scale of the canvas.
        let scale = state.matrix.meanScale
        context.scaleBy(x: 1 / scale, y: 1 / scale)
        context.setLineWidth(state.width * scale)
        context.addPath(path.dashed(phase: state.phase, lengths: state.dashes, scale: scale))
        paint()
        context.scaleBy(x: scale, y: scale)
        context.setLineWidth(state.width)
    }

    /// A gradient fills the clip, so its shape is one.
    private func shade(_ gradient: Gradient, clip: () -> Void) {
        if gradient.empty { return }
        context.saveGState()
        context.beginPath()
        clip()
        let options: CGGradientDrawingOptions = [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        if gradient.radial {
            context.drawRadialGradient(
                gradient.colors, startCenter: gradient.start, startRadius: gradient.startRadius,
                endCenter: gradient.end, endRadius: gradient.endRadius, options: options
            )
        } else {
            context.drawLinearGradient(gradient.colors, start: gradient.start, end: gradient.end, options: options)
        }
        context.restoreGState()
    }

    private func gradient(_ order: Order, at i: Int, stops count: Int) -> Gradient {
        let radial = order == .radial
        let first = i + (radial ? 8 : 6)
        var locations: [CGFloat] = []
        var components: [CGFloat] = []
        // One stop is one color; CoreGraphics wants two.
        for n in count == 1 ? [0, 0] : Array(0..<count) {
            let at = first + n * 3
            locations.append(count == 1 ? CGFloat(locations.count) : CGFloat(values[at]))
            let rgb = Int(values[at + 1])
            components += [CGFloat(rgb >> 16) / 255, CGFloat(rgb >> 8 & 255) / 255, CGFloat(rgb & 255) / 255, CGFloat(values[at + 2])]
        }
        func point(_ k: Int) -> CGPoint { CGPoint(x: CGFloat(values[i + k]), y: CGFloat(values[i + k + 1])) }
        let start = point(1)
        let end = point(radial ? 4 : 3)
        let startRadius = radial ? CGFloat(values[i + 3]) : 0
        let endRadius = radial ? CGFloat(values[i + 6]) : 0
        return Gradient(
            colors: CGGradient(colorSpace: sRGB, colorComponents: components, locations: locations, count: locations.count)!,
            radial: radial, empty: start == end && startRadius == endRadius,
            start: start, end: end, startRadius: startRadius, endRadius: endRadius
        )
    }

    private func rule(_ code: Int) -> CGPathFillRule { code == 1 ? .evenOdd : .winding }

    private func color(_ rgb: Float, _ alpha: Float) -> CGColor {
        let rgb = Int(rgb)
        return CGColor(colorSpace: sRGB, components: [CGFloat(rgb >> 16) / 255, CGFloat(rgb >> 8 & 255) / 255, CGFloat(rgb & 255) / 255, CGFloat(alpha)])!
    }
}

extension CGAffineTransform {
    /// How many pixels a unit is, on average between directions.
    var meanScale: CGFloat { abs(a * d - b * c).squareRoot() }
}

extension CGPath {
    func scaled(_ scale: CGFloat) -> CGPath {
        var transform = CGAffineTransform(scaleX: scale, y: scale)
        return copy(using: &transform) ?? self
    }

    /// The painted pieces of the path, all of it `scale` times larger.
    func dashed(phase: CGFloat, lengths: [CGFloat], scale: CGFloat) -> CGPath {
        scaled(scale).copy(dashingWithPhase: phase * scale, lengths: lengths.map { $0 * scale })
    }

    /// The path written between two positions of a checked list.
    static func path(_ values: UnsafeBufferPointer<Float>, from: Int, to end: Int) -> CGPath {
        let path = CGMutablePath()
        var k = from
        func point(_ j: Int) -> CGPoint { CGPoint(x: CGFloat(values[k + j]), y: CGFloat(values[k + j + 1])) }
        while k < end, let segment = Segment(rawValue: Int(values[k])) {
            switch segment {
            case .move: path.move(to: point(1))
            case .line: path.addLine(to: point(1))
            case .quad: path.addQuadCurve(to: point(3), control: point(1))
            case .cubic: path.addCurve(to: point(5), control1: point(1), control2: point(3))
            case .close: path.closeSubpath()
            }
            k += segment.size
        }
        return path
    }
}
