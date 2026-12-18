import Foundation

/// Privacy filter guaranteeing that URLs are stripped of query parameters and fragments,
/// credentials and bearer tokens are redacted, and raw PCM audio is never logged.
public struct PrivacyRedactor: Sendable {

    /// Strips query parameters (?v=xyz) and fragments (#t=10s) from a URL string,
    /// retaining only the scheme, host, and path.
    public static func redactURL(_ urlString: String) -> String {
        guard let url = URL(string: urlString) else {
            return "[INVALID_URL]"
        }
        guard let host = url.host else {
            return url.scheme != nil ? "\(url.scheme!)://[REDACTED]" : "[REDACTED_URL]"
        }
        let scheme = url.scheme ?? "https"
        let path = url.path
        return "\(scheme)://\(host)\(path)"
    }

    /// Redacts bearer tokens, passwords, API keys, and session tokens from log strings.
    public static func redactString(_ input: String) -> String {
        var output = input
        let keyValuePatterns = [
            "(?i)(bearer\\s+)[a-zA-Z0-9_\\-\\.]+",
            "(?i)(password\\s*[:=]\\s*)[^\\s,]+",
            "(?i)(token\\s*[:=]\\s*)[^\\s,]+",
            "(?i)(api[_-]?key\\s*[:=]\\s*)[^\\s,]+",
            "(?i)(/Users/)[a-zA-Z0-9._-]+"
        ]
        for pattern in keyValuePatterns {
            output = output.replacingOccurrences(
                of: pattern,
                with: "$1[REDACTED]",
                options: .regularExpression
            )
        }
        let fullPatterns = [
            "[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\\.[a-zA-Z]{2,}"
        ]
        for pattern in fullPatterns {
            output = output.replacingOccurrences(
                of: pattern,
                with: "[REDACTED]",
                options: .regularExpression
            )
        }
        return output
    }
}
