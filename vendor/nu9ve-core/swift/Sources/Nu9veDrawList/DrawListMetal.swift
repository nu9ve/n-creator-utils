import CoreGraphics
import Metal
import Synchronization

/// Paints lists with the GPU, for what is large and moves.
///
/// Each shape is drawn twice: first its triangles only count, in the stencil, how many times they cover each sample;
/// then a rectangle takes the color where the count says "inside". Clips are three more bits of the same stencil.
/// Edges have four samples per pixel: in small sizes `DrawList.draw(in:)` looks better.
///
/// One player paints one list at a time, from one thread; it may have several frames on their way to the GPU.
public final class DrawListMetalPlayer {
    public enum Failure: Error, Sendable {
        /// The GPU could not make a queue's texture or buffer of this size.
        case noMemory
        /// The target is not a texture this player paints: another format, or it cannot be rendered to.
        case badTarget
    }

    public let device: any MTLDevice
    public let pixelFormat: MTLPixelFormat

    private let states: States
    private let pool = Pool()
    private var samples: (any MTLTexture)?
    private var stencil: (any MTLTexture)?

    /// Compiles what it needs, so make one and keep it. `pixelFormat` is the one of the textures it will paint: 8 bits
    /// per channel without `_srgb`, because the list mixes its colors in sRGB values.
    public init(device: any MTLDevice, pixelFormat: MTLPixelFormat = .bgra8Unorm) throws {
        self.device = device
        self.pixelFormat = pixelFormat
        states = try States(device: device, pixelFormat: pixelFormat)
    }

    /// Clears `target` and paints the list on it, in a pass of `commands`. The result is premultiplied, in sRGB values.
    public func encode(_ list: DrawList, to target: any MTLTexture, in commands: any MTLCommandBuffer) throws(Failure) {
        guard target.pixelFormat == pixelFormat, target.usage.contains(.renderTarget), target.sampleCount == 1 else { throw .badTarget }
        try prepareTextures(width: target.width, height: target.height)
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = samples
        pass.colorAttachments[0].resolveTexture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .multisampleResolve
        pass.stencilAttachment.texture = stencil
        pass.stencilAttachment.loadAction = .clear
        pass.stencilAttachment.storeAction = .dontCare
        guard let memory = pool.take() ?? Memory(device: device), let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else {
            throw .noMemory
        }
        // The buffers come back when the GPU is done with them, so frames never wait for each other here.
        commands.addCompletedHandler { [pool] _ in pool.give(memory) }
        let complete = list.values.withUnsafeBufferPointer { values in
            var player = MetalPass(values: values, list: list, width: target.width, height: target.height, states: states, memory: memory, encoder: encoder)
            return player.play()
        }
        encoder.endEncoding()
        if !complete { throw .noMemory }
    }

    private func prepareTextures(width: Int, height: Int) throws(Failure) {
        if let samples, samples.width == width, samples.height == height { return }
        func texture(_ format: MTLPixelFormat) -> (any MTLTexture)? {
            let descriptor = MTLTextureDescriptor()
            descriptor.textureType = .type2DMultisample
            descriptor.pixelFormat = format
            descriptor.width = width
            descriptor.height = height
            descriptor.sampleCount = States.samples
            descriptor.usage = .renderTarget
            // Apple's GPUs keep them in the tile: they take no memory.
            descriptor.storageMode = device.supportsFamily(.apple2) ? .memoryless : .private
            return device.makeTexture(descriptor: descriptor)
        }
        samples = texture(pixelFormat)
        stencil = texture(.stencil8)
        if samples == nil || stencil == nil {
            samples = nil
            throw .noMemory
        }
    }
}

// MARK: - What lasts

/// The buffers of a frame. They grow, and are used again once the GPU is done with them.
private final class Memory: @unchecked Sendable { // in one hand at a time: the encoder's, the GPU's or the pool's
    let device: any MTLDevice
    var vertices: any MTLBuffer
    var stops: any MTLBuffer

    init?(device: any MTLDevice) {
        guard let vertices = device.makeBuffer(length: 1 << 18, options: .storageModeShared),
              let stops = device.makeBuffer(length: 1 << 14, options: .storageModeShared) else { return nil }
        self.device = device
        self.vertices = vertices
        self.stops = stops
    }

    /// A buffer at least as long as `length` with the first `used` bytes of `buffer`.
    func larger(_ buffer: any MTLBuffer, used: Int, length: Int) -> (any MTLBuffer)? {
        guard let next = device.makeBuffer(length: max(buffer.length * 2, length), options: .storageModeShared) else { return nil }
        next.contents().copyMemory(from: buffer.contents(), byteCount: used)
        return next
    }
}

private final class Pool: Sendable {
    private let free = Mutex<[Memory]>([])
    func take() -> Memory? { free.withLock { $0.popLast() } }
    func give(_ memory: Memory) { free.withLock { $0.append(memory) } }
}

private struct States {
    static let samples = 4
    /// Counts coverage, without color.
    let shape: any MTLRenderPipelineState
    let paint: any MTLRenderPipelineState
    /// Bits 0 to 4 of the stencil count the winding of the shape being drawn; 5 to 7 are how many clips hold the sample.
    let winding: any MTLDepthStencilState
    let evenOdd: any MTLDepthStencilState
    let cover: any MTLDepthStencilState
    let clean: any MTLDepthStencilState
    /// From `n` clips to `n + 1`, and back.
    let enter: [any MTLDepthStencilState]
    let leave: [any MTLDepthStencilState]

    static let clipShift: UInt32 = 5
    static let windingBits: UInt32 = 0x1F
    static let clipBits: UInt32 = 0xE0

    enum StateError: Error { case unavailable }

    init(device: any MTLDevice, pixelFormat: MTLPixelFormat) throws {
        let library = try device.makeLibrary(source: shader, options: nil)
        func pipeline(color: Bool) throws -> any MTLRenderPipelineState {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: "drawListVertex")
            descriptor.fragmentFunction = color ? library.makeFunction(name: "drawListFragment") : nil
            descriptor.rasterSampleCount = Self.samples
            descriptor.stencilAttachmentPixelFormat = .stencil8
            let attachment = descriptor.colorAttachments[0]!
            attachment.pixelFormat = pixelFormat
            if color {
                attachment.isBlendingEnabled = true
                attachment.sourceRGBBlendFactor = .one
                attachment.sourceAlphaBlendFactor = .one
                attachment.destinationRGBBlendFactor = .oneMinusSourceAlpha
                attachment.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            } else {
                attachment.writeMask = []
            }
            return try device.makeRenderPipelineState(descriptor: descriptor)
        }
        func stencil(
            _ compare: MTLCompareFunction, read: UInt32, write: UInt32, front: MTLStencilOperation, back: MTLStencilOperation
        ) throws -> any MTLDepthStencilState {
            func face(_ operation: MTLStencilOperation) -> MTLStencilDescriptor {
                let face = MTLStencilDescriptor()
                face.stencilCompareFunction = compare
                face.readMask = read
                face.writeMask = write
                face.depthStencilPassOperation = operation
                return face
            }
            let descriptor = MTLDepthStencilDescriptor()
            descriptor.frontFaceStencil = face(front)
            descriptor.backFaceStencil = face(back)
            guard let state = device.makeDepthStencilState(descriptor: descriptor) else { throw StateError.unavailable }
            return state
        }
        shape = try pipeline(color: false)
        paint = try pipeline(color: true)
        // Only where every clip holds. The reference is the number of clips, in its bits.
        winding = try stencil(.lessEqual, read: Self.clipBits, write: Self.windingBits, front: .incrementWrap, back: .decrementWrap)
        evenOdd = try stencil(.lessEqual, read: Self.clipBits, write: 1, front: .invert, back: .invert)
        // Past the reference: every clip and a count that is not zero. It leaves the count at zero for the next shape.
        cover = try stencil(.less, read: 0xFF, write: Self.windingBits, front: .zero, back: .zero)
        clean = try stencil(.always, read: 0xFF, write: Self.windingBits, front: .zero, back: .zero)
        // Turning n into n + 1 is inverting the bits in which they differ.
        let steps = (0..<UInt32(DrawList.maxClips)).map { ($0 ^ ($0 + 1)) << Self.clipShift }
        enter = try steps.map { try stencil(.less, read: 0xFF, write: $0, front: .invert, back: .invert) }
        leave = try steps.map { try stencil(.equal, read: Self.clipBits, write: $0, front: .invert, back: .invert) }
    }
}

// MARK: - One frame

/// A color or a gradient, as the shader reads it.
private struct Paint {
    /// The color; or both points of the gradient.
    var a = SIMD4<Float>()
    /// The radii, and their difference.
    var b = SIMD4<Float>()
    /// From the canvas to the space of the gradient.
    var x = SIMD2<Float>()
    var y = SIMD2<Float>()
    var origin = SIMD2<Float>()
    var alpha: Float = 1
    var kind: Int32 = 0
    var stops: Int32 = 0
    var padding: Int32 = 0

    static let linear: Int32 = 1
    static let radial: Int32 = 2
    /// Two circles whose centers are as far as their radii differ: the equation loses its square.
    static let radialEven: Int32 = 3
}

private struct Stop {
    var color: SIMD4<Float>
    /// The position is `x`.
    var position: SIMD4<Float>
}

private struct MetalPass {
    typealias Point = SIMD2<Float>

    /// A flattened path: triangles that all share a corner, whose signs add up to the winding.
    struct Shape {
        var start = 0
        var count = 0
        var low = Point(repeating: .infinity)
        var high = Point(repeating: -.infinity)
    }

    struct State {
        var matrix = CGAffineTransform.identity
        var clips: [Shape] = []
        var alpha: Float = 1
        var width: CGFloat = 1
        var cap = CGLineCap.butt
        var join = CGLineJoin.miter
        var miter: CGFloat = 10
        var phase: CGFloat = 0
        var dashes: [CGFloat] = []
    }

    struct Gradient {
        var paint: Paint
        var stops: Int
        var empty: Bool
    }

    let values: UnsafeBufferPointer<Float>
    let size: Point
    let states: States
    let memory: Memory
    let encoder: any MTLRenderCommandEncoder

    private var vertices: UnsafeMutablePointer<Point>
    private var vertexCount = 0
    private var vertexRoom: Int
    private var stopCount = 0
    private var full = false

    private var state = State()
    private var saved: [State] = []
    private var paths: [Range<Int>] = []
    /// The last triangles of each path and their matrix: a clip and the fill after it often share them.
    private var filled: [(matrix: CGAffineTransform, shape: Shape)?] = []
    private var gradients: [Gradient] = []

    init(
        values: UnsafeBufferPointer<Float>, list: DrawList, width: Int, height: Int, states: States, memory: Memory,
        encoder: any MTLRenderCommandEncoder
    ) {
        self.values = values
        self.states = states
        self.memory = memory
        self.encoder = encoder
        size = Point(Float(width), Float(height))
        vertices = memory.vertices.contents().assumingMemoryBound(to: Point.self)
        vertexRoom = memory.vertices.length / MemoryLayout<Point>.stride
        paths.reserveCapacity(list.pathCount)
        filled.reserveCapacity(list.pathCount)
        gradients.reserveCapacity(list.gradientCount)
    }

    /// False if the memory ran out. The list was checked: codes, counts and numbers are good.
    mutating func play() -> Bool {
        var size = size
        encoder.setCullMode(.none)
        encoder.setVertexBuffer(memory.vertices, offset: 0, index: 0)
        encoder.setVertexBytes(&size, length: MemoryLayout<Point>.size, index: 1)
        encoder.setFragmentBuffer(memory.stops, offset: 0, index: 1)
        var i = 0
        while !full, let order = Order(rawValue: Int(values[i])), order != .end {
            let count = order.count.map { $0.head + $0.each * Int(values[i + $0.at]) } ?? order.size
            play(order, at: i, size: count)
            i += count
        }
        return !full
    }

    private mutating func play(_ order: Order, at i: Int, size: Int) {
        func number(_ k: Int) -> CGFloat { CGFloat(values[i + k]) }
        func index(_ k: Int) -> Int { Int(values[i + k]) }
        switch order {
        case .end: break
        case .save: saved.append(state)
        case .restore:
            let previous = saved.removeLast()
            while state.clips.count > previous.clips.count { leaveClip() }
            state = previous
        case .clip: enterClip(fillShape(index(1)), evenOdd: index(2) == 1)
        case .transform:
            state.matrix = CGAffineTransform(a: number(1), b: number(2), c: number(3), d: number(4), tx: number(5), ty: number(6))
        case .path:
            paths.append((i + 2)..<(i + size))
            filled.append(nil)
        case .linear, .radial: addGradient(order, at: i, size: size)
        case .fill: paint(fillShape(index(1)), color(index(2), values[i + 3]), evenOdd: index(4) == 1)
        case .fillGradient:
            let gradient = gradients[index(2)]
            if !gradient.empty { paint(fillShape(index(1)), gradient, evenOdd: index(3) == 1) }
        case .stroke: paint(strokeShape(index(1)), color(index(2), values[i + 3]), evenOdd: false)
        case .strokeGradient:
            let gradient = gradients[index(2)]
            if !gradient.empty { paint(strokeShape(index(1)), gradient, evenOdd: false) }
        case .line:
            state.width = number(1)
            state.cap = CGLineCap(rawValue: Int32(index(2))) ?? .butt
            state.join = CGLineJoin(rawValue: Int32(index(3))) ?? .miter
            state.miter = number(4)
        case .dash:
            state.phase = number(1)
            state.dashes = (3..<max(3, size)).map(number)
        case .alpha: state.alpha = values[i + 1]
        }
    }

    // MARK: Painting

    private var clipReference: UInt32 { UInt32(state.clips.count) << States.clipShift }

    private mutating func paint(_ shape: Shape, _ gradient: Gradient, evenOdd: Bool) {
        var paint = gradient.paint
        let inverse = state.matrix.inverted()
        paint.x = Point(Float(inverse.a), Float(inverse.b))
        paint.y = Point(Float(inverse.c), Float(inverse.d))
        paint.origin = Point(Float(inverse.tx), Float(inverse.ty))
        encoder.setFragmentBufferOffset(gradient.stops * MemoryLayout<Stop>.stride, index: 1)
        self.paint(shape, paint, evenOdd: evenOdd)
    }

    private mutating func paint(_ shape: Shape, _ paint: Paint, evenOdd: Bool) {
        guard let box = rectangle(shape) else { return }
        count(shape, evenOdd: evenOdd)
        var paint = paint
        paint.alpha = state.alpha
        encoder.setRenderPipelineState(states.paint)
        encoder.setDepthStencilState(states.cover)
        encoder.setFragmentBytes(&paint, length: MemoryLayout<Paint>.stride, index: 0)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: box, vertexCount: 4)
    }

    /// Adds the winding of the shape to the stencil, inside the clips.
    private func count(_ shape: Shape, evenOdd: Bool) {
        encoder.setRenderPipelineState(states.shape)
        encoder.setDepthStencilState(evenOdd ? states.evenOdd : states.winding)
        encoder.setStencilReferenceValue(clipReference)
        encoder.drawPrimitives(type: .triangle, vertexStart: shape.start, vertexCount: shape.count)
    }

    private mutating func enterClip(_ shape: Shape, evenOdd: Bool) {
        // Without a rectangle there is nothing inside: no sample enters, and nothing is painted until it is restored.
        if let box = rectangle(shape) {
            count(shape, evenOdd: evenOdd)
            encoder.setDepthStencilState(states.enter[state.clips.count])
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: box, vertexCount: 4)
            encoder.setDepthStencilState(states.clean)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: box, vertexCount: 4)
        }
        state.clips.append(shape)
    }

    private mutating func leaveClip() {
        let reference = clipReference
        let shape = state.clips.removeLast()
        guard let box = rectangle(shape) else { return }
        encoder.setRenderPipelineState(states.shape)
        encoder.setDepthStencilState(states.leave[state.clips.count])
        encoder.setStencilReferenceValue(reference)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: box, vertexCount: 4)
    }

    /// The part of the canvas a shape may touch, as a strip. Nil if there is none.
    private mutating func rectangle(_ shape: Shape) -> Int? {
        guard shape.count > 0 else { return nil }
        let low = pointwiseMax(shape.low - 1, .zero)
        let high = pointwiseMin(shape.high + 1, size)
        guard low.x < high.x, low.y < high.y, reserve(4) else { return nil }
        let start = vertexCount
        vertices[start] = low
        vertices[start + 1] = Point(high.x, low.y)
        vertices[start + 2] = Point(low.x, high.y)
        vertices[start + 3] = high
        vertexCount += 4
        return start
    }

    private func color(_ rgb: Int, _ alpha: Float) -> SIMD4<Float> {
        SIMD4(Float(rgb >> 16) / 255, Float(rgb >> 8 & 255) / 255, Float(rgb & 255) / 255, alpha)
    }

    private func color(_ rgb: Int, _ alpha: Float) -> Paint { Paint(a: color(rgb, alpha)) }

    private mutating func addGradient(_ order: Order, at i: Int, size: Int) {
        let radial = order == .radial
        let head = radial ? 8 : 6
        let count = (size - head) / 3
        var paint = Paint()
        paint.stops = Int32(count)
        if radial {
            paint.a = SIMD4(values[i + 1], values[i + 2], values[i + 4], values[i + 5])
            let (r0, r1) = (values[i + 3], values[i + 6])
            paint.b = SIMD4(r0, r1, r1 - r0, 0)
            let dx = paint.a.z - paint.a.x, dy = paint.a.w - paint.a.y, dr = paint.b.z
            let centers = dx * dx + dy * dy
            paint.kind = abs(centers - dr * dr) <= 1e-6 * max(centers, dr * dr) ? Paint.radialEven : Paint.radial
        } else {
            paint.a = SIMD4(values[i + 1], values[i + 2], values[i + 3], values[i + 4])
            paint.kind = Paint.linear
        }
        let stride = MemoryLayout<Stop>.stride
        if (stopCount + count) * stride > memory.stops.length {
            guard let larger = memory.larger(memory.stops, used: stopCount * stride, length: (stopCount + count) * stride) else {
                full = true
                return
            }
            memory.stops = larger
            encoder.setFragmentBuffer(larger, offset: 0, index: 1)
        }
        let stops = memory.stops.contents().assumingMemoryBound(to: Stop.self) + stopCount
        for n in 0..<count {
            let at = i + head + n * 3
            stops[n] = Stop(color: color(Int(values[at + 1]), values[at + 2]), position: SIMD4(values[at], 0, 0, 0))
        }
        let empty = paint.a.x == paint.a.z && paint.a.y == paint.a.w && paint.b.z == 0
        gradients.append(Gradient(paint: paint, stops: stopCount, empty: empty))
        stopCount += count
    }

    // MARK: Shapes

    /// Makes room for more vertices. The orders already written keep the buffer they had.
    private mutating func reserve(_ count: Int) -> Bool {
        if vertexCount + count <= vertexRoom { return true }
        let stride = MemoryLayout<Point>.stride
        guard !full, let larger = memory.larger(memory.vertices, used: vertexCount * stride, length: (vertexCount + count) * stride) else {
            full = true
            return false
        }
        memory.vertices = larger
        vertices = larger.contents().assumingMemoryBound(to: Point.self)
        vertexRoom = larger.length / stride
        encoder.setVertexBuffer(larger, offset: 0, index: 0)
        return true
    }

    private mutating func fillShape(_ path: Int) -> Shape {
        if let last = filled[path], last.matrix == state.matrix { return last.shape }
        let matrix = state.matrix
        var pen = Pen(start: vertexCount)
        let range = paths[path]
        var k = range.lowerBound
        func point(_ j: Int) -> Point { Self.move(CGPoint(x: CGFloat(values[k + j]), y: CGFloat(values[k + j + 1])), matrix) }
        while k < range.upperBound, let segment = Segment(rawValue: Int(values[k])) {
            switch segment {
            case .move: move(&pen, point(1))
            case .line: line(&pen, point(1))
            case .quad: quad(&pen, point(1), point(3))
            case .cubic: cubic(&pen, point(1), point(3), point(5))
            case .close: line(&pen, pen.first)
            }
            k += segment.size
        }
        let shape = finish(&pen)
        filled[path] = (matrix, shape)
        return shape
    }

    /// The outline of a stroke, made by CoreGraphics in the space of the path and then moved to the canvas.
    private mutating func strokeShape(_ path: Int) -> Shape {
        let range = paths[path]
        let path = CGPath.path(values, from: range.lowerBound, to: range.upperBound)
        // CoreGraphics works with a fixed error: in a space much larger or smaller than the canvas it would show.
        let matrix = state.matrix
        let scale = matrix.meanScale
        let line = state.dashes.isEmpty ? path.scaled(scale) : path.dashed(phase: state.phase, lengths: state.dashes, scale: scale)
        let outline = line.copy(strokingWithWidth: state.width * scale, lineCap: state.cap, lineJoin: state.join, miterLimit: state.miter)
        let back = CGAffineTransform(scaleX: 1 / scale, y: 1 / scale).concatenating(matrix)
        var pen = Pen(start: vertexCount)
        outline.applyWithBlock { element in
            let points = element.pointee.points
            func point(_ j: Int) -> Point { Self.move(points[j], back) }
            switch element.pointee.type {
            case .moveToPoint: self.move(&pen, point(0))
            case .addLineToPoint: self.line(&pen, point(0))
            case .addQuadCurveToPoint: self.quad(&pen, point(0), point(1))
            case .addCurveToPoint: self.cubic(&pen, point(0), point(1), point(2))
            case .closeSubpath: self.line(&pen, pen.first)
            @unknown default: break
            }
        }
        return finish(&pen)
    }

    /// Where a path is being flattened.
    private struct Pen {
        /// The corner every triangle shares.
        var pivot = Point.zero
        /// The start of the subpath, and the current point.
        var first = Point.zero
        var current = Point.zero
        var began = false
        var shape: Shape
        init(start: Int) { shape = Shape(start: start) }
    }

    private static func move(_ point: CGPoint, _ m: CGAffineTransform) -> Point {
        Point(Float(m.a * point.x + m.c * point.y + m.tx), Float(m.b * point.x + m.d * point.y + m.ty))
    }

    private mutating func move(_ pen: inout Pen, _ point: Point) {
        if pen.began { line(&pen, pen.first) } else { pen.pivot = point }
        pen.began = true
        pen.first = point
        pen.current = point
        pen.shape.low = pointwiseMin(pen.shape.low, point)
        pen.shape.high = pointwiseMax(pen.shape.high, point)
    }

    private mutating func line(_ pen: inout Pen, _ point: Point) {
        guard point != pen.current, reserve(3) else { return }
        vertices[vertexCount] = pen.pivot
        vertices[vertexCount + 1] = pen.current
        vertices[vertexCount + 2] = point
        vertexCount += 3
        pen.current = point
        pen.shape.low = pointwiseMin(pen.shape.low, point)
        pen.shape.high = pointwiseMax(pen.shape.high, point)
    }

    private mutating func quad(_ pen: inout Pen, _ control: Point, _ end: Point) {
        let start = pen.current
        cubic(&pen, start + (control - start) * (2 / 3), end + (control - end) * (2 / 3), end)
    }

    private mutating func cubic(_ pen: inout Pen, _ a: Point, _ b: Point, _ end: Point) {
        let start = pen.current
        // Lines enough to stay within a tenth of a pixel of the curve.
        let bend = max(Self.squared(start - 2 * a + b), Self.squared(a - 2 * b + end)).squareRoot()
        let pieces = max(1, min(200, Int((bend * 7.5).squareRoot().rounded(.up))))
        for n in 1..<pieces {
            let t = Float(n) / Float(pieces), u = 1 - t
            let near = start * (u * u * u) + a * (3 * u * u * t)
            line(&pen, near + b * (3 * u * t * t) + end * (t * t * t))
        }
        line(&pen, end)
    }

    private static func squared(_ v: Point) -> Float { (v * v).sum() }

    private mutating func finish(_ pen: inout Pen) -> Shape {
        if pen.began { line(&pen, pen.first) }
        pen.shape.count = vertexCount - pen.shape.start
        return pen.shape
    }
}

private let shader = """
#include <metal_stdlib>
using namespace metal;

struct Paint { float4 a, b; float2 x, y, origin; float alpha; int kind, stops, padding; };
struct Stop { float4 color, position; };
struct Vertex { float4 position [[position]]; float2 canvas; };

vertex Vertex drawListVertex(uint i [[vertex_id]], const device float2 *points [[buffer(0)]], constant float2 &size [[buffer(1)]]) {
    float2 p = points[i];
    return { float4(p.x / size.x * 2 - 1, 1 - p.y / size.y * 2, 0, 1), p };
}

// The position in the gradient of a point of its space; false where nothing is painted.
static bool place(constant Paint &paint, float2 p, thread float &t) {
    float2 d = paint.a.zw - paint.a.xy;
    p -= paint.a.xy;
    if (paint.kind == 1) {
        t = dot(p, d) / dot(d, d);
        return true;
    }
    // The circles that pass through p: A t^2 - 2 B t + C = 0. The largest t with a radius from zero up.
    float r0 = paint.b.x, dr = paint.b.z;
    float A = dot(d, d) - dr * dr, B = dot(p, d) + r0 * dr, C = dot(p, p) - r0 * r0;
    if (paint.kind == 3) {
        if (B == 0) return false;
        t = C / (2 * B);
        return r0 + t * dr >= 0;
    }
    float q = B * B - A * C;
    if (q < 0) return false;
    q = sqrt(q);
    float t0 = (B + q) / A, t1 = (B - q) / A;
    t = max(t0, t1);
    if (r0 + t * dr >= 0) return true;
    t = min(t0, t1);
    return r0 + t * dr >= 0;
}

fragment float4 drawListFragment(Vertex in [[stage_in]], constant Paint &paint [[buffer(0)]], const device Stop *stops [[buffer(1)]]) {
    float4 c = paint.a;
    if (paint.kind != 0) {
        float t;
        if (!place(paint, paint.x * in.canvas.x + paint.y * in.canvas.y + paint.origin, t)) return float4(0);
        // Not premultiplied, and past the ends the color of the end.
        c = stops[0].color;
        for (int k = 1; k < paint.stops && t >= stops[k - 1].position.x; k++) {
            float from = stops[k - 1].position.x, to = stops[k].position.x;
            c = t >= to ? stops[k].color : mix(stops[k - 1].color, stops[k].color, (t - from) / (to - from));
        }
    }
    float alpha = c.a * paint.alpha;
    return float4(c.rgb * alpha, alpha);
}
"""
