import DomestiqueCore
import SwiftUI
import UniformTypeIdentifiers

/// An activity's merged FIT file as a drag: dropped on the Finder or
/// another app, it is fetched from the server then, so nothing downloads
/// until the drop.
struct ActivityFITFile: Transferable {
    let id: String
    let api: APIClient

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: UTType(filenameExtension: "fit", conformingTo: .data) ?? .data) { file in
            SentTransferredFile(try await file.api.exportActivity(id: file.id, format: .fit))
        }
    }
}

extension View {
    /// On the Mac, drags out the activity's FIT file when it has one.
    @ViewBuilder func activityFileDrag(_ d: ActivityDetail, api: APIClient, live: Bool) -> some View {
        #if os(macOS)
        if live, !d.stream.t.isEmpty {
            draggable(ActivityFITFile(id: d.activity.id, api: api))
                .help("Drag to save the FIT file")
        } else {
            self
        }
        #else
        self
        #endif
    }
}
