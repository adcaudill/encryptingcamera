import CoreGraphics

/// Rotation for on-screen controls, so icons stay upright when the phone is
/// turned while the layout itself stays in portrait (as the system Camera app
/// does).
///
/// The input is the rotation coordinator's horizon-level capture angle, the
/// same value used to orient saved photos, so the icons always match how a
/// photo taken now will be oriented. For the back camera it is 90 in portrait,
/// 0 in landscape with the top of the phone to the left, 180 with the top to
/// the right, and 270 upside down.
enum ControlRotation {
    /// Clockwise rotation in degrees, in (-180, 180], that makes controls
    /// upright for a capture rotation angle.
    static func target(forCaptureAngle angle: CGFloat) -> Double {
        normalize(90 - Double(angle))
    }

    /// The next accumulated rotation, moving from `current` to `target` the
    /// short way round. Returning an accumulated value (rather than the target
    /// itself) keeps animations from spinning 270 degrees, e.g. from -90 to 180.
    static func next(from current: Double, toward target: Double) -> Double {
        current + normalize(target - current)
    }

    /// Maps degrees into (-180, 180].
    static func normalize(_ degrees: Double) -> Double {
        var d = degrees.truncatingRemainder(dividingBy: 360)
        if d <= -180 { d += 360 }
        if d > 180 { d -= 360 }
        return d
    }
}
