import Foundation

/// Decides when an app may be muted and re-rendered.
///
/// Without the audio-capture permission macOS delivers silence rather than an
/// error, so muting on faith would leave the app silent. The app is muted only
/// after its audio has actually been heard through the tap, and released again
/// if that audio stops arriving.
public struct TapGate: Equatable, Sendable {
    public enum Action: Equatable, Sendable { case none, mute, release }

    /// Digital silence this long hands the app its own output back.
    public static let silenceLimit: TimeInterval = 5
    static let audible: Float = 1e-6

    public private(set) var isMuting = false
    private var silentFor: TimeInterval = 0

    public init() {}

    public mutating func observe(peak: Float, elapsed: TimeInterval) -> Action {
        if peak > Self.audible {
            silentFor = 0
            guard !isMuting else { return .none }
            isMuting = true
            return .mute
        }
        guard isMuting else { return .none }
        silentFor += elapsed
        guard silentFor >= Self.silenceLimit else { return .none }
        isMuting = false
        silentFor = 0
        return .release
    }

    /// The system refused the mute, so nothing may be rendered.
    public mutating func muteFailed() { isMuting = false }
}
