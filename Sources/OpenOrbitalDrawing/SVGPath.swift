import CoreGraphics
import Foundation

/// SVG path data (`M L H V C S Q T A Z`, absolute and relative) as a Core Graphics path, in the SVG's own coordinates
/// (y down). Enough for Lucide's icons; anything it can't read ends the path where it stopped (`nil` when nothing was
/// read).
public enum SVGPath {
    public static func path(_ data: String) -> CGPath? { read(data).path }

    /// The path, and whether every character of `data` was read (a path `IconPath` passed always is: a test keeps it so).
    static func read(_ data: String) -> (path: CGPath?, complete: Bool) {
        let result = read(data, recording: false)
        return (result.path, result.complete)
    }

    /// `read`, and (with `recording`) every value read, flags as 0 and 1 (tests compare them with `IconPath`'s).
    static func read(_ data: String, recording: Bool) -> (path: CGPath?, complete: Bool, values: [CGFloat]) {
        var scanner = Scanner(data)
        if recording { scanner.recorded = [] }
        let path = CGMutablePath()
        var current = CGPoint.zero, start = CGPoint.zero
        var lastControl: CGPoint?            // for S and T: the previous curve's second control point
        var lastCommand: Character = " "
        var command: Character?
        while true {
            scanner.skipSeparators()
            if let letter = scanner.letter() { command = letter }
            else if scanner.atEnd { break }
            else if command == nil { return (finish(path), false, scanner.recorded ?? []) }
            guard var c = command else { break }
            let relative = c.isLowercase
            let base = relative ? current : .zero
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: base.x + x, y: base.y + y) }
            switch c.lowercased().first! {
            case "m":
                guard let x = scanner.number(), let y = scanner.number() else { return (finish(path), false, scanner.recorded ?? []) }
                current = point(x, y); start = current
                path.move(to: current)
                c = relative ? "l" : "L"                 // more pairs after a moveto are linetos
                lastControl = nil
            case "l":
                guard let x = scanner.number(), let y = scanner.number() else { return (finish(path), false, scanner.recorded ?? []) }
                current = point(x, y); path.addLine(to: current); lastControl = nil
            case "h":
                guard let x = scanner.number() else { return (finish(path), false, scanner.recorded ?? []) }
                current = CGPoint(x: (relative ? current.x : 0) + x, y: current.y); path.addLine(to: current); lastControl = nil
            case "v":
                guard let y = scanner.number() else { return (finish(path), false, scanner.recorded ?? []) }
                current = CGPoint(x: current.x, y: (relative ? current.y : 0) + y); path.addLine(to: current); lastControl = nil
            case "c":
                guard let x1 = scanner.number(), let y1 = scanner.number(), let x2 = scanner.number(), let y2 = scanner.number(),
                      let x = scanner.number(), let y = scanner.number() else { return (finish(path), false, scanner.recorded ?? []) }
                let c1 = point(x1, y1), c2 = point(x2, y2), end = point(x, y)
                path.addCurve(to: end, control1: c1, control2: c2)
                lastControl = c2; current = end
            case "s":
                guard let x2 = scanner.number(), let y2 = scanner.number(), let x = scanner.number(), let y = scanner.number()
                else { return (finish(path), false, scanner.recorded ?? []) }
                let c1 = "CcSs".contains(lastCommand) ? reflect(lastControl ?? current, about: current) : current
                let c2 = point(x2, y2), end = point(x, y)
                path.addCurve(to: end, control1: c1, control2: c2)
                lastControl = c2; current = end
            case "q":
                guard let x1 = scanner.number(), let y1 = scanner.number(), let x = scanner.number(), let y = scanner.number()
                else { return (finish(path), false, scanner.recorded ?? []) }
                let control = point(x1, y1), end = point(x, y)
                path.addQuadCurve(to: end, control: control)
                lastControl = control; current = end
            case "t":
                guard let x = scanner.number(), let y = scanner.number() else { return (finish(path), false, scanner.recorded ?? []) }
                let control = "QqTt".contains(lastCommand) ? reflect(lastControl ?? current, about: current) : current
                let end = point(x, y)
                path.addQuadCurve(to: end, control: control)
                lastControl = control; current = end
            case "a":
                guard let rx = scanner.number(), let ry = scanner.number(), let angle = scanner.number(),
                      let large = scanner.flag(), let sweep = scanner.flag(),
                      let x = scanner.number(), let y = scanner.number() else { return (finish(path), false, scanner.recorded ?? []) }
                let end = point(x, y)
                addArc(to: path, from: current, to: end, rx: rx, ry: ry, angle: angle, large: large, sweep: sweep)
                current = end; lastControl = nil
            case "z":
                path.closeSubpath()
                current = start; lastControl = nil
                lastCommand = c
                command = nil                         // a number right after Z is an error
                continue
            default:
                return (finish(path), false, scanner.recorded ?? [])
            }
            lastCommand = c
            command = c
        }
        return (finish(path), true, scanner.recorded ?? [])
    }

    private static func finish(_ path: CGMutablePath) -> CGPath? { path.isEmpty ? nil : path.copy() }

    private static func reflect(_ p: CGPoint, about center: CGPoint) -> CGPoint { CGPoint(x: 2 * center.x - p.x, y: 2 * center.y - p.y) }

    /// The largest radius an arc is drawn with, on the 24 grid. A path's points stay inside −96…96, so a circle through
    /// two of them needs at most 136; only the scaling of a far too small radius goes beyond (`a.005 96 …` makes 9,600).
    static let maxArcRadius: CGFloat = 400

    /// An elliptical arc in SVG's endpoint form, converted to its centre form (SVG 1.1, appendix F.6.5) and added as
    /// Core Graphics arcs on a unit circle under a transform.
    static func addArc(to path: CGMutablePath, from p1: CGPoint, to p2: CGPoint, rx rxIn: CGFloat, ry ryIn: CGFloat,
                       angle: CGFloat, large: Bool, sweep: Bool) {
        if p1 == p2 { return }
        var rx = abs(rxIn), ry = abs(ryIn)
        if rx == 0 || ry == 0 { path.addLine(to: p2); return }
        let phi = angle * .pi / 180
        let cosPhi = cos(phi), sinPhi = sin(phi)
        let dx = (p1.x - p2.x) / 2, dy = (p1.y - p2.y) / 2
        let x1p = cosPhi * dx + sinPhi * dy
        let y1p = -sinPhi * dx + cosPhi * dy
        let lambda = (x1p * x1p) / (rx * rx) + (y1p * y1p) / (ry * ry)
        if lambda > 1 { rx *= sqrt(lambda); ry *= sqrt(lambda) }
        let numerator = rx * rx * ry * ry - rx * rx * y1p * y1p - ry * ry * x1p * x1p
        let denominator = rx * rx * y1p * y1p + ry * ry * x1p * x1p
        var factor = denominator == 0 ? 0 : sqrt(max(0, numerator / denominator))
        if large == sweep { factor = -factor }
        let cxp = factor * rx * y1p / ry
        let cyp = -factor * ry * x1p / rx
        let cx = cosPhi * cxp - sinPhi * cyp + (p1.x + p2.x) / 2
        let cy = sinPhi * cxp + cosPhi * cyp + (p1.y + p2.y) / 2
        func angleOf(_ ux: CGFloat, _ uy: CGFloat, _ vx: CGFloat, _ vy: CGFloat) -> CGFloat {
            let a = atan2(ux * vy - uy * vx, ux * vx + uy * vy)
            return a
        }
        let theta1 = angleOf(1, 0, (x1p - cxp) / rx, (y1p - cyp) / ry)
        var delta = angleOf((x1p - cxp) / rx, (y1p - cyp) / ry, (-x1p - cxp) / rx, (-y1p - cyp) / ry)
        if !sweep && delta > 0 { delta -= 2 * .pi }
        if sweep && delta < 0 { delta += 2 * .pi }
        // Never hand Core Graphics a value that is not finite (a radius far smaller than the distance, rounding): a line
        // to the end in its place.
        // Nor an ellipse scaled up far past the grid (a radius of .005 next to one of 96 makes the other 9,600 after the
        // scaling above): it costs much to draw and shows only as a line inside the icon's square.
        guard [cx, cy, rx, ry, theta1, delta, phi].allSatisfy(\.isFinite), rx <= maxArcRadius, ry <= maxArcRadius else {
            path.addLine(to: p2); return
        }
        let transform = CGAffineTransform(translationX: cx, y: cy).rotated(by: phi).scaledBy(x: rx, y: ry)
        path.addRelativeArc(center: .zero, radius: 1, startAngle: theta1, delta: delta, transform: transform)
    }
}

/// Reads numbers and command letters out of path data ("M3 10a2 2 0 0 1 .709-1.528", "M.5.5", "1e-3").
private struct Scanner {
    let chars: [Character]
    var i = 0
    /// Every value read, when not nil.
    var recorded: [CGFloat]?
    init(_ text: String) { chars = Array(text) }

    var atEnd: Bool { i >= chars.count }

    mutating func skipSeparators() {
        while i < chars.count, chars[i] == " " || chars[i] == "," || chars[i] == "\n" || chars[i] == "\t" || chars[i] == "\r" { i += 1 }
    }

    mutating func letter() -> Character? {
        skipSeparators()
        guard i < chars.count, chars[i].isLetter, chars[i] != "e", chars[i] != "E" else { return nil }
        defer { i += 1 }
        return chars[i]
    }

    /// An arc flag: one "0" or "1", which may be written without a separator ("a1 1 0 011 1").
    mutating func flag() -> Bool? {
        skipSeparators()
        guard i < chars.count, chars[i] == "0" || chars[i] == "1" else { return nil }
        defer { i += 1 }
        recorded?.append(chars[i] == "1" ? 1 : 0)
        return chars[i] == "1"
    }

    mutating func number() -> CGFloat? {
        skipSeparators()
        let begin = i
        if i < chars.count, chars[i] == "-" || chars[i] == "+" { i += 1 }
        var digits = false, dot = false
        while i < chars.count {
            let c = chars[i]
            if c.isASCII, c.isNumber { digits = true; i += 1 }
            else if c == ".", !dot { dot = true; i += 1 }
            else { break }
        }
        if digits, i < chars.count, chars[i] == "e" || chars[i] == "E" {
            var j = i + 1
            if j < chars.count, chars[j] == "-" || chars[j] == "+" { j += 1 }
            if j < chars.count, chars[j].isASCII, chars[j].isNumber {
                i = j
                while i < chars.count, chars[i].isASCII, chars[i].isNumber { i += 1 }
            }
        }
        guard digits else { i = begin; return nil }
        let value = Double(String(chars[begin..<i])).map { CGFloat($0) }
        if let value { recorded?.append(value) }
        return value
    }
}
