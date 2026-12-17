import Foundation

/// Parses address-bar input into a URL and formats URLs for display in the browser title bar.
public enum BrowserAddress {

    /// The prompt shown in an empty browser address field.
    public static let placeholder = "Search or enter website"

    /// URL schemes allowed to load directly inside a browser paper.
    public static let allowedSchemes: Set<String> = ["http", "https", "file", "about", "blob", "data"]

    /// Turns typed text into a navigable URL, or `nil` when the input is blank.
    ///
    /// - Input containing whitespace becomes a Google search.
    /// - Explicit schemes are allowed only when in `allowedSchemes`; others fall back to Google search.
    /// - Bare hosts use `http` for local targets (`localhost`, `.local`, `.localhost`, IPv4, bracketed IPv6)
    ///   and `https` otherwise.
    /// - Anything else becomes a Google search.
    public static func resolve(_ input: String) -> URL? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) != nil {
            return searchURL(for: trimmed)
        }
        if let scheme = explicitScheme(in: trimmed) {
            if allowedSchemes.contains(scheme) {
                return URL(string: trimmed)
            }
            if !isHostWithPort(trimmed) {
                return searchURL(for: trimmed)
            }
        }
        if let hostKind = bareHostKind(in: trimmed) {
            let prefix = hostKind == .local ? "http://" : "https://"
            if let url = URL(string: prefix + trimmed) {
                return url
            }
        }
        return searchURL(for: trimmed)
    }

    /// True when the URL's scheme is permitted to load directly in the browser.
    public static func isAllowed(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        return allowedSchemes.contains(scheme)
    }

    /// The compact label shown in the idle address well.
    ///
    /// File URLs return their last path component. Web URLs return the host without a
    /// leading `www.` (only when another dot follows, so `www.com` stays intact), with
    /// `:port` appended when present.
    public static func displayTitle(for url: URL) -> String {
        if url.isFileURL {
            let name = url.lastPathComponent
            return name.isEmpty ? url.path : name
        }
        guard let rawHost = url.host, !rawHost.isEmpty else {
            return url.absoluteString
        }
        let host: String
        let lower = rawHost.lowercased()
        if lower.hasPrefix("www.") {
            let remainder = String(rawHost.dropFirst(4))
            host = remainder.contains(".") ? remainder : rawHost
        } else {
            host = rawHost
        }
        if let port = url.port {
            return "\(host):\(port)"
        }
        return host
    }
}

// MARK: - Private

private extension BrowserAddress {
    enum HostKind {
        case local
        case remote
    }

    static func searchURL(for query: String) -> URL? {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "www.google.com"
        components.path = "/search"
        components.queryItems = [URLQueryItem(name: "q", value: query)]
        return components.url
    }

    /// Returns a lowercased RFC 3986 scheme prefix before the first `:`, if one appears before `/`, `?`, or `#`.
    static func explicitScheme(in text: String) -> String? {
        guard let colon = text.firstIndex(of: ":"), colon > text.startIndex else { return nil }
        let prefix = text[..<colon]
        if prefix.contains("/") || prefix.contains("?") || prefix.contains("#") || prefix.contains("[") {
            return nil
        }
        guard let first = prefix.first, first.isASCII, first.isLetter else { return nil }
        for ch in prefix.dropFirst() {
            let valid = ch.isASCII && (ch.isLetter || ch.isNumber || ch == "+" || ch == "-" || ch == ".")
            if !valid { return nil }
        }
        return prefix.lowercased()
    }

    static func isHostWithPort(_ text: String) -> Bool {
        if text.contains("://") { return false }
        return bareHostKind(in: text) != nil
    }

    static func authority(of text: String) -> Substring {
        if let delimiter = text.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) {
            return text[..<delimiter]
        }
        return text[...]
    }

    static func bareHostKind(in text: String) -> HostKind? {
        let auth = authority(of: text)
        guard !auth.isEmpty else { return nil }

        // Bracketed IPv6 literal, with optional :port.
        if auth.first == "[" {
            guard let close = auth.firstIndex(of: "]") else { return nil }
            let inner = auth[auth.index(after: auth.startIndex)..<close]
            guard isIPv6(inner) else { return nil }
            let rest = auth[auth.index(after: close)...]
            if rest.isEmpty { return .local }
            guard rest.first == ":", isValidPort(rest.dropFirst()) else { return nil }
            return .local
        }

        let host: Substring
        if let colon = auth.firstIndex(of: ":") {
            let portPart = auth[auth.index(after: colon)...]
            guard isValidPort(portPart) else { return nil }
            host = auth[..<colon]
        } else {
            host = auth
        }

        guard !host.isEmpty else { return nil }
        let lower = host.lowercased()

        if lower == "localhost" { return .local }
        if (lower.hasSuffix(".local") && lower.count > 6) || (lower.hasSuffix(".localhost") && lower.count > 10) {
            return isValidHostname(lower) ? .local : nil
        }
        if isIPv4(lower) { return .local }
        if lower.contains("."), isValidHostname(lower) { return .remote }
        return nil
    }

    static func isValidPort(_ text: Substring) -> Bool {
        guard !text.isEmpty, text.allSatisfy({ $0.isASCII && $0.isNumber }),
              let value = Int(text) else { return false }
        return (1...65535).contains(value)
    }

    static func isIPv4(_ host: String) -> Bool {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return false }
        return parts.allSatisfy { part in
            !part.isEmpty && part.allSatisfy { $0.isASCII && $0.isNumber } && (Int(part).map { (0...255).contains($0) } ?? false)
        }
    }

    static func isIPv6(_ host: Substring) -> Bool {
        guard host.contains(":") else { return false }
        return host.allSatisfy { ch in
            ch.isASCII && (ch.isHexDigit || ch == ":" || ch == ".")
        }
    }

    static func isValidHostname(_ host: String) -> Bool {
        guard !host.hasPrefix("."), !host.hasSuffix(".") else { return false }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        return labels.allSatisfy { label in
            guard !label.isEmpty, !label.hasPrefix("-"), !label.hasSuffix("-") else { return false }
            return label.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
        }
    }
}
