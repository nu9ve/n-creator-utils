import CoreGraphics
import Foundation
import Metal
import Nu9veJSON
import Testing
@testable import Nu9veDrawList

/// nu9ve-draw-list-v1 against `data/draw-list-examples-v1.json` and its images.
private let data = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("data")
private let examples: JSONValue = try! JSONValue(parsing: Data(contentsOf: data.appendingPathComponent("draw-list-examples-v1.json")))

struct Example: CustomTestStringConvertible, Sendable {
    let name: String
    let width: Int
    let height: Int
    let list: [Float]
    let tolerance: Tolerance
    var testDescription: String { name }

    static let valid: [Example] = examples["valid"]!.arrayValue!.map { example in
        Example(
            name: example["name"]!.stringValue!, width: example["width"]!.numberValue!.int!, height: example["height"]!.numberValue!.int!,
            list: floats(example["list"]!), tolerance: Tolerance(example["tolerance"] ?? examples["tolerance"]!)
        )
    }

    var reference: Pixels {
        let file = data.appendingPathComponent("draw-list-examples-v1/\(name).png")
        let image = CGImage(pngDataProviderSource: CGDataProvider(url: file as CFURL)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        precondition(image.width == width && image.height == height && image.alphaInfo == .last && image.bitsPerPixel == 32)
        var pixels = Pixels(width: width, height: height, rowBytes: image.bytesPerRow, bytes: [UInt8](image.dataProvider!.data! as Data))
        pixels.premultiply()
        return pixels
    }
}

struct Tolerance: Sendable {
    let different: Double
    let ssim: Double
    init(_ value: JSONValue) {
        different = value["different"]!.numberValue!.double
        ssim = value["ssim"]!.numberValue!.double
    }
}

private func floats(_ value: JSONValue) -> [Float] { value.arrayValue!.map { Float($0.numberValue!.double) } }

/// RGBA, premultiplied.
struct Pixels {
    let width: Int
    let height: Int
    var bytes: [UInt8]

    init(width: Int, height: Int, rowBytes: Int, bytes: [UInt8]) {
        self.width = width
        self.height = height
        self.bytes = (0..<height).flatMap { bytes[($0 * rowBytes)..<($0 * rowBytes + width * 4)] }
    }

    mutating func premultiply() {
        for i in stride(from: 0, to: bytes.count, by: 4) {
            for k in i..<(i + 3) { bytes[k] = UInt8((Int(bytes[k]) * Int(bytes[i + 3]) + 127) / 255) }
        }
    }

    /// The two measures of the contract (§8).
    func compare(_ other: Pixels) -> (different: Double, ssim: Double) {
        var painted = 0, different = 0
        var lights: [[Double]] = [[], []]
        for i in stride(from: 0, to: bytes.count, by: 4) {
            let a = Int(bytes[i + 3]), b = Int(other.bytes[i + 3])
            if a > 0 || b > 0 {
                painted += 1
                let far = (i..<(i + 3)).contains { k in
                    let gap = Int(bytes[k]) - Int(other.bytes[k])
                    return abs(gap) > 32 || abs(gap - a + b) > 32 // on black, on white
                }
                if far { different += 1 }
            }
            for (n, p) in [self, other].enumerated() {
                let light = 0.299 * Double(p.bytes[i]) + 0.587 * Double(p.bytes[i + 1]) + 0.114 * Double(p.bytes[i + 2])
                lights[n].append(light + 255 - Double(p.bytes[i + 3]))
            }
        }
        var total = 0.0, windows = 0
        for top in stride(from: 0, through: height - 8, by: 4) {
            for left in stride(from: 0, through: width - 8, by: 4) {
                var a = 0.0, b = 0.0, aa = 0.0, bb = 0.0, ab = 0.0
                var blank = true
                for y in top..<(top + 8) {
                    for x in left..<(left + 8) {
                        let p = lights[0][y * width + x], q = lights[1][y * width + x]
                        if p < 254.999 || q < 254.999 { blank = false }
                        a += p; b += q; aa += p * p; bb += q * q; ab += p * q
                    }
                }
                if blank { continue }
                a /= 64; b /= 64
                let va = aa / 64 - a * a, vb = bb / 64 - b * b, both = ab / 64 - a * b
                total += (2 * a * b + 6.5025) * (2 * both + 58.5225) / ((a * a + b * b + 6.5025) * (va + vb + 58.5225))
                windows += 1
            }
        }
        return (painted == 0 ? 0 : Double(different) / Double(painted), windows == 0 ? 1 : total / Double(windows))
    }
}

private func expectClose(_ pixels: Pixels, _ example: Example, _ player: String) {
    let (different, ssim) = example.reference.compare(pixels)
    if ProcessInfo.processInfo.environment["NU9VE_DRAW_LIST_REPORT"] == "1" {
        print("\(player) \(example.name): different \(different), ssim \(ssim)")
    }
    #expect(different <= example.tolerance.different, "\(player) \(example.name)")
    #expect(ssim >= example.tolerance.ssim, "\(player) \(example.name)")
}

private func paintWithMetal(_ list: DrawList, width: Int, height: Int, player: DrawListMetalPlayer, queue: any MTLCommandQueue) throws -> Pixels {
    let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: width, height: height, mipmapped: false)
    descriptor.usage = [.renderTarget, .shaderRead]
    descriptor.storageMode = .shared
    let texture = try #require(player.device.makeTexture(descriptor: descriptor))
    let commands = try #require(queue.makeCommandBuffer())
    try player.encode(list, to: texture, in: commands)
    commands.commit()
    commands.waitUntilCompleted()
    #expect(commands.error == nil)
    var bytes = [UInt8](repeating: 0, count: width * height * 4)
    texture.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
    return Pixels(width: width, height: height, rowBytes: width * 4, bytes: bytes)
}

private let hasGPU = MTLCreateSystemDefaultDevice() != nil

@Test(arguments: Example.valid) func coreGraphicsPaintsTheReference(_ example: Example) throws {
    let image = try #require(DrawList(example.list).image(width: example.width, height: example.height))
    let pixels = Pixels(width: example.width, height: example.height, rowBytes: image.bytesPerRow, bytes: [UInt8](image.dataProvider!.data! as Data))
    expectClose(pixels, example, "CoreGraphics")
}

@Test(.enabled(if: hasGPU), arguments: Example.valid) func metalPaintsTheReference(_ example: Example) throws {
    let device = try #require(MTLCreateSystemDefaultDevice())
    let player = try DrawListMetalPlayer(device: device, pixelFormat: .rgba8Unorm)
    let queue = try #require(device.makeCommandQueue())
    expectClose(try paintWithMetal(DrawList(example.list), width: example.width, height: example.height, player: player, queue: queue), example, "Metal")
}

@Test func whatThePlayerRejects() throws {
    for example in examples["invalid"]!.arrayValue! {
        let name = example["name"]!.stringValue!
        do {
            _ = try DrawList(floats(example["list"]!))
            Issue.record("accepted: \(name)")
        } catch {
            #expect(error.code.rawValue == example["problem"]!.stringValue!, "\(name)")
            #expect(error.position == example["position"]!.numberValue!.int!, "\(name)")
        }
    }
}

@Test func numbersThatAreNotFiniteAreRejected() {
    // JSON cannot write them, so they are not in the examples.
    for bad in [Float.nan, .infinity, -.infinity] {
        #expect(throws: DrawList.Problem(code: .badValue, position: 0)) { try DrawList([4, 1, 0, 0, 1, bad, 0, 0]) }
        #expect(throws: DrawList.Problem(code: .unknownCode, position: 0)) { try DrawList([bad, 0]) }
        #expect(throws: DrawList.Problem(code: .badValue, position: 0)) { try DrawList([5, bad, 0]) }
    }
}

@Test func theContextKeepsItsState() throws {
    let list = try DrawList(Example.valid.first { $0.name == "state" }!.list)
    let context = CGContext(
        data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    context.scaleBy(x: 2, y: 3)
    let before = context.ctm
    list.draw(in: context)
    #expect(context.ctm == before)
    #expect(context.boundingBoxOfClipPath == CGRect(x: 0, y: 0, width: 4, height: 8.0 / 3))
}

/// The same player with frames in flight, other sizes and a list that outgrows its first buffers.
@Test(.enabled(if: hasGPU)) func metalPaintsManyFramesAndLongLists() throws {
    let device = try #require(MTLCreateSystemDefaultDevice())
    let player = try DrawListMetalPlayer(device: device, pixelFormat: .rgba8Unorm)
    let queue = try #require(device.makeCommandQueue())
    // Each square covers the last one, with its own path and gradient; only the last color stays.
    var long: [Float] = []
    for n in 0..<4000 {
        long += [6, 0, 0, 1, 0, 1, 0, Float(n), 1, 5, 13, 0, 0, 0, 1, 8, 0, 1, 8, 8, 1, 0, 8, 4, 9, Float(n), Float(n), 0]
    }
    long.append(0)
    let pixels = try paintWithMetal(DrawList(long), width: 8, height: 8, player: player, queue: queue)
    #expect(Array(pixels.bytes.prefix(4)) == [0, 3999 >> 8, 3999 & 255, 255])

    let example = Example.valid[0]
    let list = try DrawList(example.list)
    let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 64, height: 32, mipmapped: false)
    descriptor.usage = .renderTarget
    let small = try #require(device.makeTexture(descriptor: descriptor))
    for _ in 0..<20 {
        let commands = try #require(queue.makeCommandBuffer())
        try player.encode(list, to: small, in: commands)
        commands.commit()
    }
    expectClose(try paintWithMetal(list, width: example.width, height: example.height, player: player, queue: queue), example, "Metal, after others")
}

@Test(.enabled(if: hasGPU)) func metalRejectsAnotherFormat() throws {
    let device = try #require(MTLCreateSystemDefaultDevice())
    let player = try DrawListMetalPlayer(device: device)
    let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 8, height: 8, mipmapped: false)
    descriptor.usage = .renderTarget
    let texture = try #require(device.makeTexture(descriptor: descriptor))
    let commands = try #require(device.makeCommandQueue()?.makeCommandBuffer())
    #expect(throws: DrawListMetalPlayer.Failure.badTarget) { try player.encode(DrawList([0]), to: texture, in: commands) }
}
