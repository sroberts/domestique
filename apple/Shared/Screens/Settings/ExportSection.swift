import CoreTransferable
import DomestiqueCore
import DomestiqueDesign
import SwiftUI
import UniformTypeIdentifiers

/// Settings › Export (ExportRange.svelte): everything in a date range as one
/// zip. The server builds it on request, so it downloads first, then goes
/// to a save panel (Files on iPhone and iPad), with Share beside it on iOS.
struct ExportSection: View {
    @Environment(AppModel.self) private var app

    @State private var from = ExportRange.dates(.year).from
    @State private var to = ExportRange.dates(.year).to
    @State private var files: ExportFiles = .generated
    @State private var downloading = false
    @State private var task: Task<Void, Never>?
    @State private var file: ExportedZip?
    @State private var saving = false
    @State private var status: SettingsStatus?

    var body: some View {
        Section {
            RangePicker("Quick ranges", selection: Binding(get: { ExportRange.preset(from: from, to: to) }, set: { kind in
                if let kind { (from, to) = ExportRange.dates(kind) }
            }), options: ExportRange.Kind.allCases.map { PickerOption(Optional($0), $0.label) }, size: .small)
                .listRowInsets(EdgeInsets(top: Space.s3, leading: Space.s4, bottom: Space.s3, trailing: Space.s4))
            DatePicker("From", selection: $from, in: ...Date.now, displayedComponents: .date)
            DatePicker("To", selection: $to, in: ...Date.now, displayedComponents: .date)
            Picker("Activity files", selection: $files) {
                option("Generated FIT", "One clean file per activity, merged from every recording.").tag(ExportFiles.generated)
                option("Original files", "Exactly as imported from Wahoo, Zwift or Strava. Activities without one get a generated FIT.").tag(ExportFiles.originals)
            }
            .pickerStyle(.inline)
            if let problem = ExportRange.problem(from: from, to: to) {
                Text(problem).font(.smallText).foregroundStyle(.dangerInk)
            } else {
                Button {
                    download()
                } label: {
                    HStack {
                        Label(downloading ? "Building the zip…" : "Download zip", systemImage: "arrow.down.circle")
                        if downloading { Spacer(); ProgressView().controlSize(.small) }
                    }
                }
                .disabled(downloading)
            }
            #if os(iOS)
            if let file {
                ShareLink(item: file.url) {
                    Label("Share \(file.url.lastPathComponent)", systemImage: "square.and.arrow.up")
                }
            }
            #endif
        } header: {
            Text("Export")
        } footer: {
            VStack(alignment: .leading, spacing: Space.s2) {
                StatusLine(status: status)
                SettingsNote("Everything in standard formats, for Strava, Garmin Connect, intervals.icu or a spreadsheet. The zip holds activities.csv (one row per activity: time, distance, power, heart rate, load, sources, bike), sets.csv for strength sessions, and the activity files.")
            }
        }
        .settingsRows()
        .fileExporter(isPresented: $saving, item: file, contentTypes: [.zip], defaultFilename: file?.url.lastPathComponent) { result in
            switch result {
            case .success(let url): status = .saved("Saved \(url.lastPathComponent).")
            case .failure(let e): status = .failed("Couldn't save the zip: \(e.localizedDescription)")
            }
        }
        .onChange(of: [from, to]) { status = nil }
        .onChange(of: files) { status = nil }
        .onDisappear {
            task?.cancel()
            file?.discard()
        }
    }

    private func option(_ title: String, _ note: String) -> some View {
        VStack(alignment: .leading, spacing: Space.s1) {
            Text(title)
            SettingsNote(note)
        }
    }

    private func download() {
        downloading = true
        status = nil
        let (f, t, kind) = (localDate(from), localDate(to), files)
        task = Task {
            defer { downloading = false }
            do {
                let url = try await app.api.exportRange(from: f, to: t, files: kind)
                try Task.checkCancellation()
                file?.discard()
                file = ExportedZip(url: url)
                saving = true
            } catch is CancellationError {
                // Left Settings mid-download.
            } catch {
                status = .failed(SettingsText.failure(error, verb: "export"))
            }
        }
    }
}

/// The export's presets and limits, as the PWA has them.
enum ExportRange {
    enum Kind: CaseIterable, Hashable {
        case year, twelveMonths, lastYear

        var label: String {
            switch self {
            case .year: "This year"
            case .twelveMonths: "Last 12 months"
            case .lastYear: "Last year"
            }
        }
    }

    static func dates(_ kind: Kind, now: Date = .now, calendar base: Calendar = .current) -> (from: Date, to: Date) {
        let calendar = Calendar.gregorian(like: base)
        let y = calendar.component(.year, from: now)
        let today = calendar.startOfDay(for: now)
        func day(_ y: Int, _ m: Int, _ d: Int) -> Date {
            calendar.date(from: DateComponents(year: y, month: m, day: d)) ?? today
        }
        switch kind {
        case .year: return (day(y, 1, 1), today)
        case .twelveMonths:
            let start = calendar.date(byAdding: DateComponents(year: -1, day: 1), to: today) ?? today
            return (start, today)
        case .lastYear: return (day(y - 1, 1, 1), day(y - 1, 12, 31))
        }
    }

    /// The preset the dates match; nil once they're picked by hand.
    static func preset(from: Date, to: Date, now: Date = .now) -> Kind? {
        Kind.allCases.first { k in
            let d = dates(k, now: now)
            return localDate(d.from) == localDate(from) && localDate(d.to) == localDate(to)
        }
    }

    /// The server takes at most five years at a time.
    static func problem(from: Date, to: Date, calendar: Calendar = .current) -> String? {
        let a = calendar.startOfDay(for: from), b = calendar.startOfDay(for: to)
        if b < a { return "The end date is before the start." }
        let days = calendar.dateComponents([.day], from: a, to: b).day ?? 0
        if days > 5 * 366 { return "Five years at most per download. Split it into two." }
        return nil
    }
}

/// A downloaded export, handed to the save panel as the file itself.
struct ExportedZip: Transferable, Equatable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .zip) { SentTransferredFile($0.url) }
    }

    /// The download's own folder goes with it.
    func discard() {
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }
}
