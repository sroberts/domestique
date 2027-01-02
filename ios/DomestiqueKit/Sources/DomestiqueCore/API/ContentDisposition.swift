import Foundation

/// Reads a download's file name from its Content-Disposition, made safe to
/// use as a file name: the server's own names are plain ASCII, but a raw
/// original keeps whatever it was imported as.
public enum ContentDisposition {
    /// The name from `filename*` (RFC 5987/6266, preferred) or `filename`,
    /// sanitised; nil if the header has neither.
    public static func filename(_ header: String?) -> String? {
        guard let header else { return nil }
        let params = parameters(header)
        if let ext = params["filename*"], let name = decodeExtended(ext) {
            let s = sanitize(name)
            if s != fallback { return s }
        }
        if let name = params["filename"] {
            let s = sanitize(name)
            if s != fallback { return s }
        }
        return nil
    }

    static let fallback = "download"
    static let maxLength = 128

    /// The parameters after the disposition type, names lower-cased,
    /// quoted-strings unquoted.
    static func parameters(_ header: String) -> [String: String] {
        var out: [String: String] = [:]
        var parts: [String] = []
        var cur = ""
        var quoted = false
        var escaped = false
        for ch in header {
            if escaped {
                cur.append(ch)
                escaped = false
            } else if quoted && ch == "\\" {
                cur.append(ch)
                escaped = true
            } else if ch == "\"" {
                cur.append(ch)
                quoted.toggle()
            } else if ch == ";" && !quoted {
                parts.append(cur)
                cur = ""
            } else {
                cur.append(ch)
            }
        }
        parts.append(cur)
        for part in parts.dropFirst() {
            guard let eq = part.firstIndex(of: "=") else { continue }
            let name = part[..<eq].trimmingCharacters(in: .whitespaces).lowercased()
            var value = part[part.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            if value.count >= 2, value.hasPrefix("\""), value.hasSuffix("\"") {
                value = unquote(String(value.dropFirst().dropLast()))
            }
            if !name.isEmpty && out[name] == nil { out[name] = value }
        }
        return out
    }

    private static func unquote(_ s: String) -> String {
        var out = ""
        var escaped = false
        for ch in s {
            if escaped {
                out.append(ch)
                escaped = false
            } else if ch == "\\" {
                escaped = true
            } else {
                out.append(ch)
            }
        }
        return out
    }

    /// `charset'language'percent-encoded`: UTF-8 or ISO-8859-1.
    static func decodeExtended(_ value: String) -> String? {
        let bits = value.split(separator: "'", maxSplits: 2, omittingEmptySubsequences: false)
        guard bits.count == 3 else { return nil }
        let charset = bits[0].lowercased()
        var bytes: [UInt8] = []
        var it = Array(bits[2].utf8).makeIterator()
        while let b = it.next() {
            if b == UInt8(ascii: "%") {
                guard let h = it.next(), let l = it.next(), let v = UInt8(String(bytes: [h, l], encoding: .ascii) ?? "", radix: 16)
                else { return nil }
                bytes.append(v)
            } else {
                bytes.append(b)
            }
        }
        switch charset {
        case "utf-8": return String(bytes: bytes, encoding: .utf8)
        case "iso-8859-1": return String(bytes: bytes, encoding: .isoLatin1)
        default: return nil
        }
    }

    /// A single file name: no folders, no control characters or separators,
    /// not hidden, at most `maxLength` characters with the extension kept.
    public static func sanitize(_ name: String) -> String {
        let last = name.replacingOccurrences(of: "\\", with: "/").split(separator: "/").last.map(String.init) ?? ""
        var s = String(String.UnicodeScalarView(last.unicodeScalars.map { u in
            CharacterSet.controlCharacters.contains(u) || ":*?\"<>|".unicodeScalars.contains(u) ? "_" : u
        }))
        s = s.trimmingCharacters(in: .whitespaces)
        while s.hasPrefix(".") { s.removeFirst() }
        s = s.trimmingCharacters(in: .whitespaces)
        if s.isEmpty { return fallback }
        if s.count > maxLength {
            let ext = (s as NSString).pathExtension
            let keep = ext.isEmpty || ext.count > 16 ? "" : "." + ext
            s = String(s.prefix(maxLength - keep.count)) + keep
        }
        return s
    }
}
