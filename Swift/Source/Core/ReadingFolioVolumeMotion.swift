import Foundation

/// A single lift-over arc carries the stamp above the turning/curling sheet.
struct ReadingFolioVolumePose {
    struct Leaf {
        var angle: Double, height: Double
        var visible: Bool
        var front: Int, back: Int
        // Signed curvature selects a fixed target; it is independent of page-turn rotation.
        var curl: Double = 0
    }
    struct Stamp {
        var x: Double, y: Double, z: Double, angle: Double, opacity: Double
    }
    var left: Double, right: Double, leftArt: Int, rightArt: Int
    var moving: Leaf, riffles: [Leaf], stamp: Stamp
    static let rest = 0.055, width = 0.21, flightHeight = 0.245, withdrawHeight = 0.255
    /// Scales each phase to its visible duration.
    static func clockRate(_ phase: ReadingFolioOpeningMotion.Phase) -> Double {
        switch phase {
        case .opening: return 1.2/1.95
        case .turning: return 0.82/1.90
        case .closing: return 0.65/1.30
        default: return 1
        }
    }
    private static func ease(_ t: Double) -> Double { ReadingFolioMotion.ease(t) }
    private static func mix(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b-a)*t }
    private static func restingStamp(_ side: Double, width: Double) -> Stamp {
        let angle = rest*(2*side-1), x = width*(side-0.5)
        return Stamp(x: cos(angle)*x, y: sin(angle)*x, z: 0, angle: angle, opacity: 1)
    }
    static func sample(_ motion: ReadingFolioOpeningMotion, closing: Self? = nil, pageWidth: Double = width, stampClearance: Double = 0) -> Self {
        let width = pageWidth
        let flightHeight = (pageWidth == Self.width ? Self.flightHeight : Self.flightHeight * (pageWidth/Self.width)) + stampClearance
        let withdrawHeight = (pageWidth == Self.width ? Self.withdrawHeight : Self.withdrawHeight * (pageWidth/Self.width)) + stampClearance
        let art = ReadingFolioOpeningMotion.leaves(motion.spread)
        let destination = ReadingFolioOpeningMotion.leaves(motion.destination)
        let side = motion.spread == 2 ? 1.0 : 0.0
        var p = Self(left: -rest, right: rest, leftArt: art.left, rightArt: art.right,
                     moving: Leaf(angle: rest, height: 0, visible: false, front: 0, back: 0),
                     riffles: [], stamp: restingStamp(side, width: width))
        switch motion.phase {
        case .closed:
            p.left = -.pi*0.98; p.right = 0.45; p.stamp.opacity = 0
        case .open: break
        case .opening:
            let t = motion.elapsed/1.2, opening = ease(t/0.65)
            p.left = mix(-.pi*0.98, -rest, opening); p.right = mix(0.45, rest, opening)
            for i in 0..<3 {
                let f = ease((t-0.18-Double(i)*0.09)/0.35), angle = rest + (.pi-2*rest)*f
                p.riffles.append(Leaf(angle: angle, height: 0.00599*(1-cos(angle)) + Double(6-i)*width/180*sin(.pi*f),
                                     visible: f > 0 && f < 1, front: i == 1 ? 1 : 0, back: 0, curl: 0.9*sin(.pi*f)))
            }
            // Arrive from above while the final riffle settles; never approach over the lower rim.
            p.stamp.y += flightHeight*(1-ease((t-0.64)/0.36))
            p.stamp.opacity = ease((t-0.59)/0.12)
        case .turning:
            let t = motion.elapsed/0.82, u = ease(t), turn = ease((t-0.22)/0.56)
            let nextSide = motion.destination == 2 ? 1.0 : 0.0
            p.stamp = restingStamp(mix(side, nextSide, u), width: width)
            // One parameter, no per-segment easing/stops, no downward excursion past the paper rim.
            p.stamp.y += 4*flightHeight*u*(1-u)
            p.stamp.x += (motion.forward ? 1 : -1)*0.014*sin(2 * .pi*u)
            let f = motion.forward ? turn : 1-turn, angle = rest + (.pi-2*rest)*f
            p.moving = Leaf(angle: angle, height: 0.00599*(1-cos(angle)) + 3*width/180*sin(.pi*turn),
                            visible: turn > 0 && turn < 1,
                            front: motion.forward ? art.right : destination.right,
                            back: motion.forward ? destination.left : art.left,
                            curl: (motion.forward ? -1 : 1)*0.9*sin(.pi*turn))
            // Swap resting artwork only when the moving sheet covers it, never at lift-off.
            if turn > 0 {
                if motion.forward { p.rightArt = destination.right }
                else { p.leftArt = destination.left }
            }
            if turn == 1 { p.leftArt = destination.left; p.rightArt = destination.right }
        case .closing:
            guard let start = closing else { return p }
            p = start
            let t = motion.elapsed/0.65, fold = ease((t-0.40)/0.60)
            // Hold the current sheet, lift clear, then close. An already airborne stamp
            // need not jump even higher; this absolute height also keeps it inside the view.
            p.stamp.y = mix(start.stamp.y, max(start.stamp.y,withdrawHeight), ease(t/0.40))
            p.stamp.opacity *= 1-ease((t-0.42)/0.23)
            p.left = mix(start.left, -.pi*0.98, fold); p.right = mix(start.right, 0.45, fold)
            p.moving.angle = mix(start.moving.angle, 0.45, fold)
            p.moving.curl = start.moving.curl*(1-fold)
            for i in p.riffles.indices {
                p.riffles[i].angle = mix(start.riffles[i].angle, 0.45, fold)
                p.riffles[i].curl = start.riffles[i].curl*(1-fold)
            }
        }
        return p
    }
}

/// Two persistent physical leaves: A=(card/blank), B=(blank/card).
/// Neither identity nor ink changes at a turning/open state boundary.
struct ReadingFolioBoundPaperPose {
    static let artwork = [(front:1,back:0),(front:0,back:1)]
    static let middle = 0.00599
    struct Sheet { var x: Double, y: Double, angle: Double, curl: Double }
    var sheets: [Sheet], leftBase: Double, rightBase: Double
    static func sample(_ motion: ReadingFolioOpeningMotion, pose p: ReadingFolioVolumePose) -> Self {
        let rest = ReadingFolioVolumePose.rest, height = middle*(1+cos(rest)), depth = 0.002
        let vx = -sin(rest)*height, vy = cos(rest)*height
        let active: Int? = motion.hasTurningPage ? min(motion.spread,motion.destination) : nil
        var fractions = [Double](), sheets = [Sheet]()
        for i in 0..<2 {
            if active == i {
                let fraction = min(1,max(0,(p.moving.angle-rest)/(.pi-2*rest)))
                // The old replacement leaf included a 9µm right-side lift. A permanent
                // leaf must meet the exact right rest plane instead of snapping down.
                let baseline = middle*(1-cos(rest))*(1-fraction)
                sheets.append(Sheet(x:0,y:p.moving.height-baseline,angle:p.moving.angle,curl:p.moving.curl))
                fractions.append(fraction)
            } else if i < motion.spread {
                sheets.append(Sheet(x:cos(p.left)*vx-sin(p.left)*vy,y:sin(p.left)*vx+cos(p.left)*vy,angle:.pi+p.left,curl:0))
                fractions.append(1)
            } else {
                sheets.append(Sheet(x:0,y:0,angle:p.right,curl:0)); fractions.append(0)
            }
        }
        func ease(_ x:Double)->Double { ReadingFolioMotion.ease(x) }
        if active != 0 && fractions[0] == 1 { sheets[0].y -= depth*ease((fractions[1]-0.6)/0.3) }
        if active != 1 && fractions[1] == 0 { sheets[1].y -= depth*(1-ease(fractions[0]/0.3)) }
        return Self(sheets:sheets,
            leftBase:-depth*(ease(fractions[0]/0.3)+ease(fractions[1]/0.3)),
            rightBase:-depth*(2-ease((fractions[0]-0.7)/0.3)-ease((fractions[1]-0.7)/0.3)))
    }
}
