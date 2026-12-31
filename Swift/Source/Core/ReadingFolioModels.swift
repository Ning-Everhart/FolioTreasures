import Foundation

/// Each book opens on a card, turns to an empty spread, then reveals the opposite card.
struct ReadingFolioSource: Equatable {
    let id: String, title: String
    let color: UInt32
    var wholeDisplayScale: Double { id == "nasa" ? 0.88 : 1 }
    static let all: [Self] = [
        .init(id:"hanzi", title:"字构之庭", color:0x607D60),
        .init(id:"aic", title:"画间盛放", color:0x286C5B),
        .init(id:"met", title:"万象宝阁", color:0x3F5880),
        .init(id:"rijksmuseum", title:"金光长廊", color:0x284C7A),
        .init(id:"apod", title:"一日一宇宙", color:0x344B6B),
        .init(id:"nasa", title:"星海航仪", color:0x637C99),
        .init(id:"wiktionary", title:"万语旅函", color:0x3E7B7E),
        .init(id:"wgd", title:"词根森林", color:0x597B43),
    ]

    /// Original sample text for the two visible cards. Replace it with your own copy.
    var cards: [ReadingFolioCard] {
        let copy: [(String, String)]
        switch id {
        case "hanzi":
            copy = [
                ("窗前的竹", "斜阳落上书案，窗棂把竹影分成几笔。风一吹，刚刚收住的那一捺，又往纸边长了一点。"),
                ("方寸之间", "把一个字放回方格里，先看它没有落墨的地方。两笔之间留了一条小径，足够一只蚂蚁慢慢走过。")
            ]
        case "aic":
            copy = [
                ("花园的颜色", "远看是一片春天。走近一点，草地上有灰紫、暖黄，甚至藏着一小笔红。"),
                ("门前的守望者", "最后一位观众离开以后，石狮子还望着台阶。一片叶子落在它的爪尖，替今天的展览签了名。")
            ]
        case "met":
            copy = [
                ("拱门里的光", "午后的阳光越过石拱，静静移向展厅深处。它在金边停了一瞬，又把细细的影子送上墙面。"),
                ("珐琅的蓝", "小小的蓝色吊坠在指尖转了半圈。金色的边沿先亮起来，随后，深蓝里浮出一层浅浅的绿。")
            ]
        case "rijksmuseum":
            copy = [
                ("画框以外", "走廊里最亮的一束光落在地板上。人群慢慢散去，画里的黄昏还停留在那扇窗前。"),
                ("白瓷上的花", "一朵蓝花从瓷片中央伸出两片叶。笔尖收得很轻，釉面却把那一点蓝留了下来。")
            ]
        case "apod":
            copy = [
                ("月牙的背面", "天色将晚，月牙刚从屋檐边升起。等眼睛适应了夜色，那道细弧旁边，渐渐显出一个安静的圆。"),
                ("夜色的空白", "试着把星星之间的空白也画下来。先画两颗很近的星，再留出足够大的地方，等第三颗出现。")
            ]
        case "nasa":
            copy = [
                ("星图的边缘", "沿着纸上的弧线往前，星星在页边停下了。把下一页摊开，两段金色的轨道恰好相接。"),
                ("一夜的刻度", "将望远镜对准屋顶的尖角，记下一颗星的位置。喝完一杯热茶再抬头，它已经越过了烟囱。")
            ]
        case "wiktionary":
            copy = [
                ("远方的来信", "信封辗转了许多地方。邮戳叠在一起，地址已经模糊，问候却仍然清清楚楚。"),
                ("口袋里的词", "把今天学会的词写在小纸签上。等到下一次旅行，就用它向街角的店主问一声早安。")
            ]
        case "wgd":
            copy = [
                ("橡树的年轮", "林间散落着几片橡叶。把其中一片夹进书里，细小的叶脉便在纸上投出另一棵树。"),
                ("枝头的词", "如果每一个词都长在树上，词典大概会有四季。今天翻开的这一页，正是新芽初生的时候。")
            ]
        default:
            return []
        }
        return copy.enumerated().map { index, entry in
            let page = index == 0 ? 1 : 5
            return ReadingFolioCard(id: id + "." + String(page), title: entry.0, punched: true, page: page, body: entry.1)
        }
    }
}

struct ReadingFolioCard: Equatable {
    let id: String, title: String, punched: Bool, page: Int, body: String
}

enum ReadingFolioMotion {
    static func ease(_ value: Double) -> Double {
        let t = min(1, max(0, value))
        return t * t * t * (t * (t * 6 - 15) + 10)
    }
}

/// A display-link's first timestamp can precede synchronous scene preparation.
/// Anchor at callback delivery instead, so loading never consumes the opening riffle.
/// Reset when stopped/backgrounded; ignore stale samples without moving the anchor back.
struct ReadingFolioOpeningClock {
    private var previous: Double?
    mutating func reset() { previous = nil }
    mutating func delta(timestamp: Double, now: Double) -> Double {
        guard timestamp.isFinite, now.isFinite else { return 0 }
        guard let previous else {
            self.previous = max(timestamp, now)
            return 0
        }
        guard timestamp > previous else { return 0 }
        self.previous = timestamp
        return timestamp - previous
    }
}

/// Book animation starts only after the selected scene is ready.
struct ReadingFolioOpeningMotion {
    enum Phase: Equatable { case closed, opening, open, turning, closing }
    private(set) var phase: Phase = .closed
    private(set) var spread = 0
    private(set) var destination = 0
    private(set) var elapsed = 0.0
    private var closingFrom = 1.0
    private var closingIntroTime = 0.0
    private var closingTurn: Double?
    static let spreadCount = 3
    var isAnimating: Bool { phase == .opening || phase == .turning || phase == .closing }
    var visible: Bool { phase != .closed }
    var canTurn: Bool { phase == .open }
    var amount: Double {
        switch phase {
        case .closed: return 0
        case .opening: return ReadingFolioMotion.ease(elapsed / 1.2)
        case .closing: return closingFrom * (1 - ReadingFolioMotion.ease(elapsed / 0.65))
        default: return 1
        }
    }
    var turn: Double {
        if phase == .closing, let closingTurn { return closingTurn }
        return phase == .turning ? ReadingFolioMotion.ease(elapsed / 0.82) : 0
    }
    var hasTurningPage: Bool { phase == .turning || (phase == .closing && closingTurn != nil) }
    var riffleTime: Double? {
        if phase == .opening { return elapsed }
        if phase == .closing, closingIntroTime > 0, closingFrom > 0 {
            return closingIntroTime * amount / closingFrom
        }
        return nil
    }
    var appearance: ReadingFolioOpeningAppearance { .init(amount: amount) }
    var stampOnRight: Bool {
        stampSide >= 0.5
    }
    /// Continuous blank-leaf placement. Never teleport or disappear at mid-turn.
    var stampSide: Double {
        let from = spread == 2 ? 1.0 : 0.0
        guard hasTurningPage else { return from }
        let to = destination == 2 ? 1.0 : 0.0
        return from + (to - from) * ReadingFolioMotion.ease((turn - 0.15) / 0.7)
    }
    var stampLift: Double {
        guard hasTurningPage else { return 0 }
        return max(0, sin(.pi * turn)) * amount
    }
    /// The turning sheet must meet the resting leaf before it is removed.
    /// A constant 3pt offset hides the returning stamp during the final frames.
    var turningPageElevation: Double {
        guard hasTurningPage else { return 0 }
        return 3 * max(0, sin(.pi * turn))
    }
    var stampOpacity: Double {
        ReadingFolioMotion.ease((amount - 0.75) / 0.25)
    }
    var forward: Bool { destination > spread }
    // Texture atlas half: 0 is decorated blank paper, 1 carries source-specific art/seal.
    static func leaves(_ spread: Int) -> (left: Int, right: Int) {
        switch spread {
        case 0: return (0, 1)
        case 1: return (0, 0)
        default: return (1, 0)
        }
    }
    mutating func open(reduced: Bool) {
        guard phase == .closed else { return }
        spread = 0; destination = 0; elapsed = 0; closingFrom = 1
        closingIntroTime = 0; closingTurn = nil
        phase = reduced ? .open : .opening
    }
    mutating func move(_ delta: Int, reduced: Bool) {
        guard canTurn else { return }
        destination = min(Self.spreadCount - 1, max(0, spread + min(1, max(-1, delta))))
        guard destination != spread else { return }
        elapsed = 0
        if reduced { spread = destination } else { phase = .turning }
    }
    /// Card-preview return preserves its original leaf; ordinary gallery open still starts at zero.
    mutating func reopenCurrentSpread(reduced: Bool) {
        guard phase == .closed else { return }
        destination = spread; elapsed = 0; closingFrom = 1
        closingIntroTime = 0; closingTurn = nil
        phase = reduced ? .open : .opening
    }
    mutating func close(reduced: Bool) {
        guard visible, phase != .closing else { return }
        closingFrom = amount
        closingIntroTime = phase == .opening ? elapsed : 0
        closingTurn = phase == .turning ? turn : nil
        elapsed = 0
        phase = reduced || closingFrom == 0 ? .closed : .closing
    }
    mutating func settle() {
        switch phase {
        case .opening: phase = .open
        case .turning: spread = destination; phase = .open
        case .closing: phase = .closed
        default: break
        }
        elapsed = 0
    }
    mutating func advance(_ dt: Double) {
        guard isAnimating, dt.isFinite, dt > 0 else { return }
        let duration = phase == .opening ? 1.2 : phase == .turning ? 0.82 : 0.65
        elapsed = min(duration, elapsed + dt)
        if elapsed >= duration { settle() }
    }
}

/// A single original gallery object participates throughout the transition.
/// No cover-copy swap or implicit opacity animation at the closing boundary.
struct ReadingFolioOpeningAppearance {
    let amount: Double
    init(amount: Double) { self.amount = amount.isFinite ? min(1, max(0, amount)) : 0 }
    var cover: Double { 1 - ReadingFolioMotion.ease(amount / 0.7) }
    var pages: Double { ReadingFolioMotion.ease((amount - 0.12) / 0.65) }
    var adjacent: Double { 1 - 0.9 * amount }
    var closedControls: Double { 1 - amount }
}
