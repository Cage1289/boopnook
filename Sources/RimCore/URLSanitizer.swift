import Foundation

/// Removes tracking parameters from a copied link.
///
/// The link is edited as text: parameters that stay keep their exact bytes,
/// because re-encoding a query can invalidate a signature or one-time token.
public enum URLSanitizer {
    public struct Result: Equatable, Sendable {
        public let url: String
        public let removed: [String]
    }

    static let trackers: Set<String> = [
        "fbclid", "gclid", "dclid", "gbraid", "wbraid", "msclkid", "yclid",
        "mc_cid", "mc_eid", "igshid", "twclid", "ttclid", "li_fat_id", "mibextid",
    ]

    /// A link carrying one of these may be signed over its whole query, or be
    /// single use, so it is left exactly as copied.
    static let authParameters: Set<String> = [
        "sig", "hmac", "code", "state", "otp", "ticket", "nonce", "auth", "key", "apikey", "api_key",
        "oobcode", "key-pair-id", "x-amz-credential",
    ]

    static func carriesCredentials(_ name: String) -> Bool {
        authParameters.contains(name) || name.contains("token") || name.contains("signature")
    }

    /// Returns nil when the text is not a single web link.
    public static func clean(_ text: String) -> Result? {
        guard !text.contains(where: \.isWhitespace),
              let components = URLComponents(string: text),
              let scheme = components.scheme?.lowercased(), ["http", "https"].contains(scheme),
              components.host != nil else { return nil }

        let fragmentStart = text.firstIndex(of: "#") ?? text.endIndex
        guard let queryStart = text[..<fragmentStart].firstIndex(of: "?") else {
            return Result(url: text, removed: [])
        }
        let pairs = text[text.index(after: queryStart)..<fragmentStart]
            .split(separator: "&", omittingEmptySubsequences: false)
        func name(of pair: Substring) -> String {
            let raw = String(pair.prefix { $0 != "=" })
            return (raw.removingPercentEncoding ?? raw).lowercased()
        }
        guard !pairs.contains(where: { carriesCredentials(name(of: $0)) }) else {
            return Result(url: text, removed: [])
        }
        var removed: [String] = []
        let kept = pairs.filter { pair in
                let name = name(of: pair)
                guard name.hasPrefix("utm_") || trackers.contains(name) else { return true }
                removed.append(name)
                return false
            }
        guard !removed.isEmpty else { return Result(url: text, removed: []) }

        let query = kept.joined(separator: "&")
        let url = String(text[..<queryStart]) + (kept.isEmpty ? "" : "?" + query) + String(text[fragmentStart...])
        return Result(url: url, removed: removed)
    }
}
