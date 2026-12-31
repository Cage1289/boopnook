import Foundation

/// Hands memory back to macOS after something large has closed. Views free
/// what they used, but the allocator keeps the pages in case they are wanted.
@MainActor
public enum Housekeeping {
    private static var waiting = false

    public static func tidySoon() {
        guard !waiting else { return }
        waiting = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            MainActor.assumeIsolated { waiting = false }
            DispatchQueue.global(qos: .utility).async { malloc_zone_pressure_relief(nil, 0) }
        }
    }
}
