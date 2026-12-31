import Foundation
import CoreGraphics

/// The book stays open. A first tap lifts the card and a second tap starts reading.
struct ReadingFolioOpenCardMotion {
    enum Phase { case idle, sliding, peeking, expanding, reading, collapsing, returning }
    private(set) var phase: Phase = .idle
    private(set) var elapsed = 0.0
    private var fromLift = 1.0, fromExpansion = 1.0, fromInk = 0.0
    // Paper keeps its original trajectory. Ink appears only once that paper is still.
    private let paperOpenDuration = 0.65, inkRevealDuration = 0.30
    private let paperCloseDuration = 0.50, inkFadeDuration = 0.14
    private var inkFadeHold: Double { fromInk * inkFadeDuration }
    var holdsPreview: Bool { phase != .idle }
    var isAnimating: Bool { [.sliding, .expanding, .collapsing, .returning].contains(phase) }
    var canExpand: Bool { phase == .peeking }
    var canReturn: Bool { phase == .peeking }
    var showsReading: Bool { [.expanding, .reading, .collapsing].contains(phase) }
    private func ease(_ t: Double) -> Double { min(1, max(0, ReadingFolioMotion.ease(t))) }
    var lift: Double {
        switch phase {
        case .idle: return 0
        case .sliding: return ease(elapsed / 0.80)
        case .returning: return fromLift * (1 - ease(elapsed / 0.70))
        default: return 1
        }
    }
    var expansion: Double {
        switch phase {
        case .expanding: return fromExpansion + (1 - fromExpansion) * ease(elapsed / paperOpenDuration)
        case .reading: return 1
        case .collapsing: return fromExpansion * (1 - ease((elapsed - inkFadeHold) / paperCloseDuration))
        default: return 0
        }
    }
    var inkOpacity: Double {
        switch phase {
        case .expanding: return ease((elapsed - paperOpenDuration) / inkRevealDuration)
        case .reading: return 1
        case .collapsing:
            return inkFadeHold > 0 ? fromInk * (1 - ease(elapsed / inkFadeHold)) : 0
        default: return 0
        }
    }
    var swings: (tag: Double, charm: Double, tassel: Double) {
        guard phase == .sliding || phase == .returning else { return (0, 0, 0) }
        let end = phase == .sliding ? 1.05 : 0.85
        let envelope = ease(elapsed / 0.20) * (1 - ease((elapsed - end + 0.55) / 0.55))
        return (0.045 * envelope * sin(elapsed * 7), -0.035 * envelope * sin(elapsed * 7 - 0.35),
                0.08 * envelope * sin(elapsed * 8 - 0.7))
    }
    @discardableResult mutating func begin(reduced: Bool) -> Bool {
        guard phase == .idle else { return false }
        phase = reduced ? .peeking : .sliding; elapsed = 0; return true
    }
    @discardableResult mutating func expand(reduced: Bool) -> Bool {
        guard canExpand else { return false }
        fromExpansion = 0; phase = reduced ? .reading : .expanding; elapsed = 0; return true
    }
    @discardableResult mutating func collapse(reduced: Bool) -> Bool {
        guard phase == .reading || phase == .expanding else { return false }
        fromExpansion = expansion; fromInk = inkOpacity
        phase = reduced ? .peeking : .collapsing; elapsed = 0; return true
    }
    @discardableResult mutating func putBack(reduced: Bool) -> Bool {
        guard phase == .sliding || phase == .peeking else { return false }
        fromLift = lift; phase = reduced ? .idle : .returning; elapsed = 0; return true
    }
    mutating func cancel() { self = Self() }
    mutating func settle() {
        switch phase {
        case .sliding, .collapsing: phase = .peeking
        case .expanding: phase = .reading
        case .returning: phase = .idle
        default: break
        }
        elapsed = 0
    }
    mutating func advance(_ dt: Double) {
        guard isAnimating, dt.isFinite, dt > 0 else { return }
        let duration = phase == .sliding ? 1.05 : phase == .returning ? 0.85 :
            phase == .expanding ? paperOpenDuration + inkRevealDuration : inkFadeHold + paperCloseDuration
        elapsed = min(duration, elapsed + dt)
        if elapsed >= duration { settle() }
    }
}

/// Text is typeset at its final width and screen position, independent of the growing paper.
enum ReadingFolioReadingLayout {
    static func textFrame(paper: CGRect, target: CGRect) -> CGRect {
        target.insetBy(dx: 40, dy: 38).offsetBy(dx: -paper.minX, dy: -paper.minY)
    }
}
