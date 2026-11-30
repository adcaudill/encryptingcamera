import CoreGraphics
import Foundation

/// A lens button: a zoom factor on the active capture device, and the value
/// shown to the user (relative to the wide camera, as in the system Camera app).
struct ZoomOption: Equatable, Sendable, Identifiable {
    /// The device's `videoZoomFactor` for this option.
    let factor: CGFloat
    /// The zoom shown to the user, e.g. 0.5, 1, 3.
    let display: CGFloat

    var id: CGFloat { factor }
}

/// Zoom options for a capture device, derived from its lens layout.
///
/// A virtual device (e.g. `.builtInTripleCamera`) starts at its widest lens at
/// zoom factor 1 and switches to the next lens at each of its
/// `virtualDeviceSwitchOverVideoZoomFactors`. Users expect "1×" to mean the
/// wide camera, so when the widest lens is the ultra wide, displayed values
/// are scaled so the wide camera reads 1.
struct LensOptions: Equatable, Sendable {
    let options: [ZoomOption]
    /// The factor to start at: the wide camera ("1×").
    let defaultFactor: CGFloat
    /// Upper limit for pinch zoom (device factor).
    let maxFactor: CGFloat
    /// Multiply a device factor by this to get the displayed zoom.
    let displayMultiplier: CGFloat

    /// Most digital zoom offered beyond the longest lens, as the system
    /// Camera app does (e.g. 3× telephoto → 15× maximum).
    static let digitalZoomBeyondLongestLens: CGFloat = 5

    /// A single-lens device (e.g. the front camera, or a wide-only iPhone).
    static let single = LensOptions(ultraWideFirst: false, switchOverFactors: [], deviceMaxFactor: 1)

    /// - Parameters:
    ///   - ultraWideFirst: Whether the device's widest constituent lens is the
    ///     ultra wide (true for triple and dual-wide cameras).
    ///   - switchOverFactors: The device's lens switch-over zoom factors.
    ///   - deviceMaxFactor: The device's `maxAvailableVideoZoomFactor`.
    init(ultraWideFirst: Bool, switchOverFactors: [CGFloat], deviceMaxFactor: CGFloat) {
        let switchOvers = switchOverFactors.filter { $0 > 1 }.sorted()
        let multiplier: CGFloat = ultraWideFirst ? 1 / (switchOvers.first ?? 2) : 1
        let factors = [1] + switchOvers
        options = factors.map { ZoomOption(factor: $0, display: $0 * multiplier) }
        displayMultiplier = multiplier
        defaultFactor = ultraWideFirst ? (switchOvers.first ?? 1) : 1
        let longest = factors.last ?? 1
        maxFactor = max(defaultFactor, min(deviceMaxFactor, longest * Self.digitalZoomBeyondLongestLens))
    }

    /// The option a zoom factor falls under: the longest lens at or below it.
    func activeOption(for factor: CGFloat) -> ZoomOption? {
        options.last { $0.factor <= factor + 0.01 } ?? options.first
    }

    /// Displayed zoom for a device factor.
    func display(for factor: CGFloat) -> CGFloat {
        factor * displayMultiplier
    }

    /// Clamps a factor to the usable zoom range.
    func clamp(_ factor: CGFloat) -> CGFloat {
        min(max(factor, options.first?.factor ?? 1), maxFactor)
    }

    /// Formats a displayed zoom value: "0.5", "1", "3", "2.4".
    static func label(_ display: CGFloat) -> String {
        let rounded = (display * 10).rounded() / 10
        if rounded == rounded.rounded() {
            return String(Int(rounded))
        }
        return String(format: "%.1f", rounded)
    }
}
