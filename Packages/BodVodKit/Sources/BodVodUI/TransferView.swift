import BodVodCore
import SwiftUI
import UniformTypeIdentifiers

/// Wraps an export so SwiftUI's `fileExporter` can write it.
///
/// `.json` rather than a custom type: the whole point is that the file opens in any
/// text editor, and a bespoke UTI would make it look like something only this app can
/// read.
struct ExportDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }

    let data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

/// Moving your history off this device and back onto another.
///
/// A file, not a cloud. Both goals — "get my data onto my new phone" and "get it back
/// after reinstalling" — are met by a file you own and move yourself, with no server
/// in the middle and nothing to trust. That keeps the app's central promise intact:
/// nothing leaves the device unless you personally move it.
struct TransferSection: View {
    @Environment(\.colorScheme) private var scheme
    @Bindable var model: AppModel

    @State private var isExporting = false
    @State private var isImporting = false
    @State private var exportDocument: ExportDocument?
    /// Set once a file has been read and validated, so the user can see what it would
    /// do before it does it.
    @State private var pendingImport: (archive: ExportArchive, plan: DataTransfer.MergePlan)?
    @State private var message: String?
    @State private var isError = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Your data")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.inkPrimary.resolve(scheme))

            Text(
                "Export writes a readable JSON file you own — move it to another device "
                    + "however you like, or keep it as a backup and import it after "
                    + "reinstalling. Nothing is uploaded anywhere."
            )
            .font(.caption2)
            .foregroundStyle(Theme.inkSecondary.resolve(scheme))
            .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Button {
                    prepareExport()
                } label: {
                    Label("Export", systemImage: "square.and.arrow.up")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(model.sessions.isEmpty)

                Button {
                    isImporting = true
                } label: {
                    Label("Import", systemImage: "square.and.arrow.down")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            if model.sessions.isEmpty {
                Text("Nothing to export yet.")
                    .font(.caption2)
                    .foregroundStyle(Theme.inkMuted.resolve(scheme))
            }

            // Confirmation, because import changes history. Showing the plan first is
            // the difference between "trust me" and "here is exactly what will happen".
            if let pending = pendingImport {
                importConfirmation(pending)
            }

            if let message {
                Text(message)
                    .font(.caption2)
                    .foregroundStyle(isError ? Theme.statusCritical : Theme.statusGood)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .card(padding: 12)
        .fileExporter(
            isPresented: $isExporting,
            document: exportDocument,
            contentType: .json,
            defaultFilename: DataTransfer.suggestedFileName(for: model.asOf)
        ) { result in
            switch result {
            case let .success(url):
                report("Exported to \(url.lastPathComponent).", isError: false)
            case let .failure(error):
                report("Export failed: \(error.localizedDescription)", isError: true)
            }
        }
        .fileImporter(
            isPresented: $isImporting,
            allowedContentTypes: [.json],
            allowsMultipleSelection: false
        ) { result in
            handlePicked(result)
        }
    }

    // MARK: Export

    private func prepareExport() {
        do {
            let data = try DataTransfer.export(
                profile: model.profile,
                recovery: model.recovery,
                sessions: model.sessions,
                exportedAt: model.asOf
            )
            exportDocument = ExportDocument(data: data)
            isExporting = true
        } catch {
            report("Could not build the export: \(error)", isError: true)
        }
    }

    // MARK: Import

    private func handlePicked(_ result: Result<[URL], Error>) {
        switch result {
        case let .failure(error):
            report("Could not open that file: \(error.localizedDescription)", isError: true)

        case let .success(urls):
            guard let url = urls.first else { return }
            do {
                let data = try Data(contentsOf: url)
                // Validation happens here, before anything is offered to the user and
                // long before anything is written.
                let archive = try DataTransfer.archive(from: data)
                let plan = DataTransfer.plan(importing: archive, into: model.sessions)
                pendingImport = (archive: archive, plan: plan)
                message = nil
            } catch let error as ArchiveError {
                // `ArchiveError` is written to be read by a person, so it is shown as-is.
                report(error.description, isError: true)
            } catch {
                report("Could not read that file: \(error.localizedDescription)", isError: true)
            }
        }
    }

    private func importConfirmation(
        _ pending: (archive: ExportArchive, plan: DataTransfer.MergePlan)
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Import this file?")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.inkPrimary.resolve(scheme))

            if pending.plan.isEmpty {
                Text(
                    "Everything in it is already on this device — \(pending.plan.unchanged) "
                        + "session\(pending.plan.unchanged == 1 ? "" : "s") match. "
                        + "Importing would change nothing."
                )
                .font(.caption2)
                .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    line("Adds", "\(pending.plan.added.count) sessions")
                    if pending.plan.updated.count > 0 {
                        line("Updates", "\(pending.plan.updated.count) already here")
                    }
                    if pending.plan.unchanged > 0 {
                        line("Already matching", "\(pending.plan.unchanged)")
                    }
                    line("Keeps untouched", "\(pending.plan.untouched) of yours")
                }
                Text(
                    "Nothing on this device is deleted. Sessions the file does not mention "
                        + "are left exactly as they are."
                )
                .font(.caption2)
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
                .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 8) {
                Button("Import") {
                    Task { await apply(pending.archive) }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(pending.plan.isEmpty)

                Button("Cancel") { pendingImport = nil }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
        .padding(10)
        .background(Theme.surfaceRaised.resolve(scheme))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    private func line(_ label: String, _ value: String) -> some View {
        HStack(spacing: 6) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
                .frame(width: 118, alignment: .leading)
            Text(value)
                .font(.caption2)
                .foregroundStyle(Theme.inkSecondary.resolve(scheme))
        }
    }

    private func apply(_ archive: ExportArchive) async {
        let count = await model.importArchive(archive)
        pendingImport = nil
        if let error = model.storeError {
            report("Import failed: \(error)", isError: true)
        } else {
            report("Imported \(count) session\(count == 1 ? "" : "s").", isError: false)
        }
    }

    private func report(_ text: String, isError: Bool) {
        message = text
        self.isError = isError
    }
}
