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

    /// Where the arm sits for a given fraction through the track. Unknown
    /// progress (radio, streams) keeps the stylus on the lead-in groove.
    public func playingAngle(progress: Double?) -> Double {
        let p = min(max(progress ?? 0, 0), 1)
        let radius = outerGroove - (outerGroove - innerGroove) * p
        return angle(forRadius: radius) ?? restAngle
    }
}

/// How the turntable fits inside a rectangle, in units of the record radius.
public struct TurntableLayout: Equatable, Sendable {
    public var showTonearm: Bool
    public var showPlinth: Bool

    public init(showTonearm: Bool, showPlinth: Bool) {
        self.showTonearm = showTonearm
        self.showPlinth = showPlinth
    }

    /// The record takes 2 radii; the tonearm needs room on the right.
    public var contentWidthUnits: Double { showTonearm ? 2.5 : 2.0 }
    public var contentHeightUnits: Double { 2.0 }
    public var paddingUnits: Double { showPlinth ? 0.2 : 0.05 }
    public var widthUnits: Double { contentWidthUnits + 2 * paddingUnits }
    public var heightUnits: Double { contentHeightUnits + 2 * paddingUnits }

    public func size(forRecordRadius r: Double) -> (width: Double, height: Double) {
        (widthUnits * r, heightUnits * r)
    }

    public func recordRadius(fittingWidth width: Double, height: Double) -> Double {
        max(0, min(width / widthUnits, height / heightUnits))
    }

    /// Record centre measured from the bottom-left of the rectangle.
    public func recordCenter(fittingWidth width: Double, height: Double) -> (x: Double, y: Double) {
        let r = recordRadius(fittingWidth: width, height: height)
        let originX = (width - widthUnits * r) / 2
        let originY = (height - heightUnits * r) / 2
        return (originX + (paddingUnits + 1) * r, originY + (paddingUnits + 1) * r)
    }
}
