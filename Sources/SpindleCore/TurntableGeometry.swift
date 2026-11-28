import Foundation

/// Tonearm geometry in units of the record radius, with the record centre at
/// the origin and y pointing up. The arm hangs straight down from its pivot at
/// angle 0; positive angles rotate counterclockwise (Core Animation on macOS).
public struct TonearmGeometry: Equatable, Sendable {
    public var pivotX: Double
    public var pivotY: Double
    public var armLength: Double
    /// Parked on the rest post, just outside the record.
    public var restAngle: Double
    /// Lead-in groove and run-out groove radii.
    public var outerGroove: Double
    public var innerGroove: Double

    public init(
        pivotX: Double = 1.14,
        pivotY: Double = 0.74,
        armLength: Double = 1.55,
        restAngle: Double = 6 * .pi / 180,
        outerGroove: Double = 0.93,
        innerGroove: Double = 0.47
    ) {
        self.pivotX = pivotX
        self.pivotY = pivotY
        self.armLength = armLength
        self.restAngle = restAngle
        self.outerGroove = outerGroove
        self.innerGroove = innerGroove
    }

    public func stylus(at angle: Double) -> (x: Double, y: Double) {
        (pivotX + armLength * sin(angle), pivotY - armLength * cos(angle))
    }

    public func distanceFromCenter(at angle: Double) -> Double {
        let p = stylus(at: angle)
        return (p.x * p.x + p.y * p.y).squareRoot()
    }

    /// The arm angle that puts the stylus on a groove of radius `r`, found by
    /// sweeping clockwise from rest and bisecting the first crossing.
    public func angle(forRadius r: Double) -> Double? {
        var previous = restAngle
        guard distanceFromCenter(at: previous) > r else { return nil }
        let step = 0.5 * .pi / 180
        var candidate = restAngle - step
        while candidate > -.pi / 2 {
            if distanceFromCenter(at: candidate) <= r {
                var outside = previous
                var inside = candidate
                for _ in 0..<48 {
                    let mid = (outside + inside) / 2
                    if distanceFromCenter(at: mid) > r { outside = mid } else { inside = mid }
                }
                return (outside + inside) / 2
            }
            previous = candidate
            candidate -= step
        }
        return nil
    }

    /// The arm angle that points the stylus at a deck point (record-centred
    /// units, y away from you). Used when the arm is dragged by hand.
    public func angle(towardX x: Double, y: Double) -> Double {
        atan2(x - pivotX, pivotY - y)
    }

    /// Fraction through the track for a stylus at `angle`, or nil when the
    /// stylus is off the grooved area (on the rest, or past the label).
    public func progress(atAngle angle: Double, tolerance: Double = 0.04) -> Double? {
        let r = distanceFromCenter(at: angle)
        guard r <= outerGroove + tolerance, r >= innerGroove - tolerance else { return nil }
        return min(max((outerGroove - r) / (outerGroove - innerGroove), 0), 1)
    }

    /// Where the arm sits for a given fraction through the track. Unknown
    /// progress (radio, streams) keeps the stylus on the lead-in groove.
    public func playingAngle(progress: Double?) -> Double {
        let p = min(max(progress ?? 0, 0), 1)
        let radius = outerGroove - (outerGroove - innerGroove) * p
        return angle(forRadius: radius) ?? restAngle
    }
}

/// How the turntable fits inside a rectangle, in units of the record radius.
///
/// The deck is laid out flat with its origin at the centre of the plinth box,
/// y up, z out of the deck towards the viewer. With a tilt, the deck leans
/// back (top edge away from you) and is viewed in perspective, the same way
/// Core Animation draws it: rotate about x by -tilt, then divide by
/// (1 - z / eyeDistance).
public struct TurntableLayout: Equatable, Sendable {
    public var showTonearm: Bool
    public var showPlinth: Bool
    /// Radians the deck leans back. 0 draws it flat, face on.
    public var tilt: Double

    public static let eyeDistanceUnits = 7.0
    public static let plinthThicknessUnits = 0.13
    /// Room for the soft shadow the deck casts on the desktop.
    public static let shadowMarginUnits = 0.14
    /// Height of the highest part (tonearm) above the deck surface.
    public static let armHeightUnits = 0.09

    public init(showTonearm: Bool, showPlinth: Bool, tilt: Double = 0) {
        self.showTonearm = showTonearm
        self.showPlinth = showPlinth
        self.tilt = tilt
    }

    /// The record takes 2 radii; the tonearm needs room on the right.
    public var contentWidthUnits: Double { showTonearm ? 2.5 : 2.0 }
    public var contentHeightUnits: Double { 2.0 }
    public var paddingUnits: Double { showPlinth ? 0.2 : 0.05 }
    public var widthUnits: Double { contentWidthUnits + 2 * paddingUnits }
    public var heightUnits: Double { contentHeightUnits + 2 * paddingUnits }
    public var isPerspective: Bool { tilt > 0 }

    /// Record centre in deck units (the plinth box is centred on the origin).
    public var recordOffset: (x: Double, y: Double) {
        (-widthUnits / 2 + paddingUnits + 1, 0)
    }

    /// Projects a deck point (units of the record radius) to the screen plane.
    public func project(x: Double, y: Double, z: Double) -> (x: Double, y: Double) {
        guard isPerspective else { return (x, y) }
        let c = cos(tilt), s = sin(tilt)
        let y2 = y * c + z * s
        let z2 = -y * s + z * c
        let scale = Self.eyeDistanceUnits / (Self.eyeDistanceUnits - z2)
        return (x * scale, y2 * scale)
    }

    /// Bounds of everything drawn, after projection, in units of the record radius.
    public var projectedBounds: (minX: Double, minY: Double, maxX: Double, maxY: Double) {
        let hw = widthUnits / 2, hh = heightUnits / 2
        guard isPerspective else { return (-hw, -hh, hw, hh) }
        let m = Self.shadowMarginUnits
        let bottom = showPlinth ? -Self.plinthThicknessUnits : 0
        var points: [(Double, Double, Double)] = []
        for x in [-hw - m, hw + m] { for y in [-hh - m, hh + m] { points.append((x, y, bottom)) } }
        for x in [-hw, hw] { for y in [-hh, hh] { points.append((x, y, Self.armHeightUnits)) } }
        let projected = points.map { project(x: $0.0, y: $0.1, z: $0.2) }
        return (projected.map(\.x).min()!, projected.map(\.y).min()!,
                projected.map(\.x).max()!, projected.map(\.y).max()!)
    }

    public func size(forRecordRadius r: Double) -> (width: Double, height: Double) {
        let b = projectedBounds
        return ((b.maxX - b.minX) * r, (b.maxY - b.minY) * r)
    }

    public func recordRadius(fittingWidth width: Double, height: Double) -> Double {
        let b = projectedBounds
        return max(0, min(width / (b.maxX - b.minX), height / (b.maxY - b.minY)))
    }

    /// Where the deck origin lands, measured from the bottom-left of the
    /// rectangle, so the projected drawing is centred in it.
    public func deckOrigin(fittingWidth width: Double, height: Double) -> (x: Double, y: Double) {
        let r = recordRadius(fittingWidth: width, height: height)
        let b = projectedBounds
        return (width / 2 - (b.minX + b.maxX) / 2 * r, height / 2 - (b.minY + b.maxY) / 2 * r)
    }

    /// Record centre measured from the bottom-left of the rectangle (flat layout).
    public func recordCenter(fittingWidth width: Double, height: Double) -> (x: Double, y: Double) {
        let r = recordRadius(fittingWidth: width, height: height)
        let origin = deckOrigin(fittingWidth: width, height: height)
        return (origin.x + recordOffset.x * r, origin.y + recordOffset.y * r)
    }
}
