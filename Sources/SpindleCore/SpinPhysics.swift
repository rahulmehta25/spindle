import Foundation

/// Platter motion with inertia. A real turntable takes a moment to reach speed
/// and coasts when you stop it, so velocity approaches the target exponentially
/// instead of jumping.
public struct SpinPhysics: Sendable, Equatable {
    /// Radians, kept in [0, 2π).
    public private(set) var angle: Double = 0
    /// Radians per second.
    public private(set) var velocity: Double = 0
    /// Seconds to cover ~63% of the gap when speeding up.
    public var spinUpTimeConstant: Double
    /// Seconds to cover ~63% of the gap when slowing down.
    public var spinDownTimeConstant: Double
    /// Below this speed (rad/s) a stopping platter snaps to rest.
    public var restThreshold: Double = 0.02

    public init(spinUpTimeConstant: Double = 0.35, spinDownTimeConstant: Double = 0.6) {
        self.spinUpTimeConstant = spinUpTimeConstant
        self.spinDownTimeConstant = spinDownTimeConstant
    }

    public static func angularVelocity(rpm: Double) -> Double {
        rpm * 2 * .pi / 60
    }

    public var isAtRest: Bool { velocity == 0 }

    public func isSettled(at target: Double, tolerance: Double = 0.001) -> Bool {
        abs(velocity - target) <= tolerance
    }

    /// A hand on the record: pins it at `angle` with no velocity. Releasing
    /// is just stepping again; the platter picks the record back up with the
    /// normal spin-up curve.
    public mutating func hold(at angle: Double) {
        let wrapped = angle.truncatingRemainder(dividingBy: 2 * .pi)
        self.angle = wrapped < 0 ? wrapped + 2 * .pi : wrapped
        velocity = 0
    }

    /// Seconds of audio that pass under the stylus for `radians` of rotation.
    public static func seconds(forRotation radians: Double, rpm: Double) -> Double {
        guard rpm > 0 else { return 0 }
        return radians / (2 * .pi) * (60 / rpm)
    }

    public mutating func step(dt rawDt: Double, targetVelocity: Double) {
        guard rawDt > 0 else { return }
        // Clamp so a long stall (sleep, a dropped frame burst) does not teleport the record.
        let dt = min(rawDt, 0.1)
        let tau = abs(targetVelocity) > abs(velocity) ? spinUpTimeConstant : spinDownTimeConstant
        let blend = 1 - exp(-dt / max(tau, 0.0001))
        velocity += (targetVelocity - velocity) * blend
        if targetVelocity == 0, abs(velocity) < restThreshold {
            velocity = 0
        }
        angle = (angle + velocity * dt).truncatingRemainder(dividingBy: 2 * .pi)
        if angle < 0 { angle += 2 * .pi }
    }
}
