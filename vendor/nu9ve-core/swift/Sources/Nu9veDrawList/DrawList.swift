/// A drawing of nu9ve-draw-list-v1, already checked: whoever paints it meets no surprises halfway.
///
/// `draw(in:)` paints it with CoreGraphics and ``DrawListMetalPlayer`` with the GPU.
public struct DrawList: Sendable {
    /// The numbers of the list, its end included.
    public let values: [Float]
    /// How many paths and gradients it numbers.
    public let pathCount: Int
    public let gradientCount: Int

    /// Clips a list may have at once (§2).
    public static let maxClips = 7

    /// Why a list is rejected (§7), and where the code of that order is.
    public struct Problem: Error, Equatable, Sendable {
        public enum Code: String, Sendable {
            case unknownCode = "unknown_code"
            case truncated
            case badValue = "bad_value"
            case unknownPath = "unknown_path"
            case unknownGradient = "unknown_gradient"
            case unbalanced
            case tooDeep = "too_deep"
            case trailing
        }
        public let code: Code
        public let position: Int
    }

    /// Checks the whole list and keeps it.
    public init(_ values: [Float]) throws(Problem) {
        var checker = Checker()
        // Typed throws do not cross `withUnsafeBufferPointer`, so the problem comes out as a value.
        if let problem = values.withUnsafeBufferPointer({ checker.check($0) }) { throw problem }
        self.values = values
        pathCount = checker.paths
        gradientCount = checker.gradients
    }

    /// Checks and copies a list that lives in someone else's memory, such as a JavaScript `Float32Array`.
    public init(copying values: UnsafeBufferPointer<Float>) throws(Problem) {
        try self.init(Array(values))
    }
}

/// The codes of the list (§2).
enum Order: Int {
    case end, save, restore, clip, transform, path, linear, radial, fill, fillGradient, stroke, strokeGradient, line, dash, alpha

    /// Values it takes, its code included, when that does not depend on a count.
    var size: Int {
        switch self {
        case .end, .save, .restore: 1
        case .alpha: 2
        case .clip, .strokeGradient: 3
        case .fillGradient, .stroke: 4
        case .fill, .line: 5
        case .transform: 7
        case .path, .linear, .radial, .dash: 0
        }
    }

    /// Where its count is, how many values each counted thing takes and how many come before them.
    var count: (at: Int, each: Int, head: Int)? {
        switch self {
        case .path: (1, 1, 2)
        case .linear: (5, 3, 6)
        case .radial: (7, 3, 8)
        case .dash: (2, 1, 3)
        default: nil
        }
    }
}

/// The codes of a path (§3).
enum Segment: Int {
    case move, line, quad, cubic, close

    /// Values it takes, its code included.
    var size: Int {
        switch self {
        case .move, .line: 3
        case .quad: 5
        case .cubic: 7
        case .close: 1
        }
    }
}

private struct Checker {
    var paths = 0
    var gradients = 0

    /// The first problem, or nil.
    mutating func check(_ values: UnsafeBufferPointer<Float>) -> DrawList.Problem? {
        var clips = 0
        var saved: [Int] = []
        var i = 0
        func problem(_ code: DrawList.Problem.Code) -> DrawList.Problem { .init(code: code, position: i) }
        while true {
            guard i < values.count else { return problem(.truncated) }
            guard let code = whole(values[i], 0...14), let order = Order(rawValue: code) else { return problem(.unknownCode) }
            var size = order.size
            if let (at, each, head) = order.count {
                guard i + at < values.count else { return problem(.truncated) }
                let least = order == .linear || order == .radial ? 1 : 0
                guard let count = whole(values[i + at], least...(1 << 24)), order != .dash || count % 2 == 0 else {
                    return problem(.badValue)
                }
                size = head + each * count
            }
            guard i + size <= values.count else { return problem(.truncated) }
            for k in i..<(i + size) where !values[k].isFinite { return problem(.badValue) }
            var good = true
            switch order {
            case .end:
                if !saved.isEmpty { return problem(.unbalanced) }
                if i + 1 != values.count { return .init(code: .trailing, position: i + 1) }
                return nil
            case .save:
                saved.append(clips)
            case .restore:
                guard let last = saved.popLast() else { return problem(.unbalanced) }
                clips = last
            case .transform:
                good = Double(values[i + 1]) * Double(values[i + 4]) - Double(values[i + 2]) * Double(values[i + 3]) != 0
            case .path:
                good = isPath(values, from: i + 2, to: i + size)
                paths += 1
            case .linear, .radial:
                let head = order == .linear ? 6 : 8
                good = areStops(values, from: i + head, to: i + size)
                if order == .radial { good = good && values[i + 3] >= 0 && values[i + 6] >= 0 }
                gradients += 1
            case .line:
                good = values[i + 1] > 0 && whole(values[i + 2], 0...2) != nil && whole(values[i + 3], 0...2) != nil && values[i + 4] > 0
            case .dash:
                var longest: Float = 0
                for k in (i + 3)..<max(i + 3, i + size) {
                    if values[k] < 0 { good = false }
                    longest = max(longest, values[k])
                }
                if size > 3 && longest == 0 { good = false }
            case .alpha:
                good = (0...1).contains(values[i + 1])
            case .clip, .fill, .fillGradient, .stroke, .strokeGradient:
                guard paths > 0, whole(values[i + 1], 0...(paths - 1)) != nil else { return problem(.unknownPath) }
                if order == .fillGradient || order == .strokeGradient {
                    guard gradients > 0, whole(values[i + 2], 0...(gradients - 1)) != nil else { return problem(.unknownGradient) }
                }
                if order == .fill || order == .stroke { good = isColor(values[i + 2], values[i + 3]) }
                if order == .clip || order == .fill || order == .fillGradient {
                    good = good && whole(values[i + size - 1], 0...1) != nil
                }
                if good && order == .clip {
                    clips += 1
                    if clips > DrawList.maxClips { return problem(.tooDeep) }
                }
            }
            if !good { return problem(.badValue) }
            i += size
        }
    }

    private func whole(_ value: Float, _ range: ClosedRange<Int>) -> Int? {
        guard value.isFinite, value >= Float(range.lowerBound), value <= Float(range.upperBound), value == value.rounded(.towardZero) else {
            return nil
        }
        return Int(value)
    }

    private func isColor(_ rgb: Float, _ alpha: Float) -> Bool { whole(rgb, 0...0xFFFFFF) != nil && (0...1).contains(alpha) }

    private func isPath(_ values: UnsafeBufferPointer<Float>, from: Int, to end: Int) -> Bool {
        var k = from
        while k < end {
            guard let code = whole(values[k], 0...4), let segment = Segment(rawValue: code), k > from || segment == .move else { return false }
            k += segment.size
        }
        return k == end
    }

    private func areStops(_ values: UnsafeBufferPointer<Float>, from: Int, to end: Int) -> Bool {
        var last: Float = 0
        for k in stride(from: from, to: end, by: 3) {
            guard values[k] >= last, values[k] <= 1, isColor(values[k + 1], values[k + 2]) else { return false }
            last = values[k]
        }
        return true
    }
}
