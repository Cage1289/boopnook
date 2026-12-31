import Foundation
import RimCore

/// Somewhere sound can go.
public struct SoundOutput: Equatable, Sendable, Identifiable {
    public enum Kind: Sendable { case builtIn, wireless, airPlay, display, other }
    public let id: String
    public let name: String
    public let kind: Kind
    public let isCurrent: Bool
    public init(id: String, name: String, kind: Kind, isCurrent: Bool = false) {
        self.id = id
        self.name = name
        self.kind = kind
        self.isCurrent = isCurrent
    }

    /// There is room for a few, so what someone would reach for comes first.
    var rank: Int {
        if isCurrent { return 0 }
        switch kind {
        case .wireless: return 1
        case .builtIn: return 2
        case .airPlay: return 3
        case .display: return 4
        case .other: return 5
        }
    }

    public var symbol: String {
        let lower = name.lowercased()
        if lower.contains("airpods max") { return "airpodsmax" }
        if lower.contains("airpods pro") { return "airpodspro" }
        if lower.contains("airpods") { return "airpods" }
        switch kind {
        case .builtIn: return lower.contains("headphone") ? "headphones" : "laptopcomputer"
        case .wireless: return "headphones"
        case .airPlay: return "airplayaudio"
        case .display: return "display"
        case .other: return "hifispeaker.fill"
        }
    }
}

@MainActor
public protocol OutputControlling: AnyObject {
    func outputs() -> [SoundOutput]
    func choose(_ id: String)
    func observeOutputs(_ handler: @escaping @MainActor () -> Void) -> Lease
    /// 0...1, or nil when the thing does not say.
    func battery(of name: String, reply: @escaping @MainActor (Double?) -> Void)
}

/// Reads a battery level out of macOS's own Bluetooth report.
public enum AccessoryBattery {
    public static func level(of name: String, in report: Data) -> Double? {
        guard let root = try? JSONSerialization.jsonObject(with: report) as? [String: Any],
              let controllers = root["SPBluetoothDataType"] as? [[String: Any]] else { return nil }
        for controller in controllers {
            for entry in controller["device_connected"] as? [[String: Any]] ?? [] {
                guard let facts = entry[name] as? [String: Any] else { continue }
                func percent(_ key: String) -> Double? {
                    (facts["device_batteryLevel" + key] as? String)
                        .flatMap { Double($0.trimmingCharacters(in: CharacterSet(charactersIn: "% "))) }
                        .map { min(1, max(0, $0 / 100)) }
                }
                // Two buds are as good as the emptier one.
                return percent("Main") ?? [percent("Left"), percent("Right")].compactMap { $0 }.min()
            }
        }
        return nil
    }
}

/// Says hello when headphones connect, and moves sound between outputs.
public final class OutputWatch: RimModule {
    public static let id = ModuleID("outputs")
    public static let title = "Headphones and Outputs"
    public static let estimatedIdleCost = IdleCost.none

    private let context: ModuleContext
    private let control: OutputControlling
    private var current: SoundOutput?

    public init(context: ModuleContext, control: OutputControlling) {
        self.context = context
        self.control = control
    }

    public func start() throws {
        // What is already connected is not news.
        current = outputs.first(where: \.isCurrent)
        context.scope.hold(control.observeOutputs { [weak self] in self?.changed() })
    }

    public func stop() { current = nil }

    public var outputs: [SoundOutput] {
        control.outputs().sorted { ($0.rank, $0.name, $0.id) < ($1.rank, $1.name, $1.id) }
    }

    public func choose(_ id: String) {
        guard outputs.contains(where: { $0.id == id && !$0.isCurrent }) else { return }
        control.choose(id)
    }

    private func changed() {
        let next = outputs.first(where: \.isCurrent)
        guard next?.id != current?.id else { return }
        current = next
        guard let next else { return }
        guard next.kind == .wireless else { return say(next, nil) }
        control.battery(of: next.name) { [weak self] level in
            guard let self, current?.id == next.id else { return }
            say(next, level)
        }
    }

    private func say(_ output: SoundOutput, _ level: Double?) {
        context.bus.publish(HUDRequested(HUDState(kind: .device, level: level, text: output.name,
                                                  symbol: output.symbol)))
    }
}
