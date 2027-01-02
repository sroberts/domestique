import Foundation

/// Writes a multipart/form-data body to a file, streaming each file in, so a
/// gigabyte Strava export never has to fit in memory and the upload can run
/// from disk.
enum Multipart {
    /// The form field internal/api's upload reads every part from.
    static let field = "file"
    static let chunk = 1 << 20

    static func write(files: [URL], boundary: String, to out: URL) throws {
        guard FileManager.default.createFile(atPath: out.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: out.path])
        }
        let sink = try FileHandle(forWritingTo: out)
        defer { try? sink.close() }
        for file in files {
            // Files from a document picker are security scoped.
            let scoped = file.startAccessingSecurityScopedResource()
            defer { if scoped { file.stopAccessingSecurityScopedResource() } }
            try sink.write(contentsOf: Data(header(for: file.lastPathComponent, boundary: boundary).utf8))
            let source = try FileHandle(forReadingFrom: file)
            defer { try? source.close() }
            while let data = try source.read(upToCount: chunk), !data.isEmpty {
                try sink.write(contentsOf: data)
            }
            try sink.write(contentsOf: Data("\r\n".utf8))
        }
        try sink.write(contentsOf: Data("--\(boundary)--\r\n".utf8))
    }

    static func header(for name: String, boundary: String) -> String {
        "--\(boundary)\r\n"
            + "Content-Disposition: form-data; name=\"\(field)\"; filename=\"\(escape(name))\"\r\n"
            + "Content-Type: application/octet-stream\r\n\r\n"
    }

    /// As browsers do for a form's file names.
    static func escape(_ name: String) -> String {
        name.replacingOccurrences(of: "\"", with: "%22")
            .replacingOccurrences(of: "\r", with: "%0D")
            .replacingOccurrences(of: "\n", with: "%0A")
    }
}
