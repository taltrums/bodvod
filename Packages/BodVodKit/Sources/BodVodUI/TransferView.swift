import BodVodCore
import BodVodSecurity
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    /// `.bodvod` encrypted backups. Derived from the extension rather than declared in
    /// an Info.plist, so the same code works in the macOS host and the iOS app.
    static let bodvodBackup = UTType(filenameExtension: "bodvod", conformingTo: .data) ?? .data
}

/// Wraps an export so SwiftUI's `fileExporter` can write it.
///
/// The plain export is `.json` rather than a custom type: the whole point is that it
/// opens in any text editor. Encrypted backups are `.bodvod`, because they are only
/// readable with the key — pretending otherwise would be worse.
struct ExportDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json, .bodvodBackup] }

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
    var restoreOnly = false
    var onRestored: (() -> Void)? = nil

    @State private var isExporting = false
    @State private var isImporting = false
    @State private var isApplyingImport = false
    @State private var exportDocument: ExportDocument?
    @State private var exportType: UTType = .json
    @State private var exportFilename = ""
    /// An encrypted backup this device's key could not open, awaiting a recovery key.
    @State private var lockedBackup: Data?
    @State private var recoveryInput = ""
    /// Set when a backup was opened with a recovery key on a device with no key of its
    /// own; adopted once the import is applied, so the written-down key keeps working.
    @State private var keyToAdopt: String?
    @State private var shownRecoveryKey: String?

    private let keys = BackupKeyManager()
    /// Set once a file has been read and validated, so the user can see what it would
    /// do before it does it.
    @State private var pendingImport: (archive: ExportArchive, plan: DataTransfer.MergePlan)?
    @State private var message: String?
    @State private var isError = false

    private var hasHistory: Bool {
        !model.sessions.isEmpty || !model.profile.lifestyleEntries.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 2) {
                Text(restoreOnly ? "Choose a backup" : "Your data")
                    .scaledFont(13, weight: .semibold)
                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                InfoButton(topic: .backups)
            }

            if restoreOnly {
                Text("Choose a BodVod backup or a JSON export. Encrypted backups may need the recovery key.")
                    .font(.caption)
                    .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                importButton
            } else {
                Text(
                    "Export your workouts, lifestyle log, profile and recovery settings. "
                        + "Your notes and manual sleep are included. Apple Health readings stay out of exports. "
                        + "Your iPhone's own iCloud or computer backup also includes your log. "
                        + "An encrypted backup uses a recovery key. Saved routines stay on this device."
                )
                .font(.caption2)
                .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 8) {
                    Button {
                        prepareExport(encrypted: false)
                    } label: {
                        Label("Export JSON", systemImage: "square.and.arrow.up")
                            .font(.caption)
                    }
                    .buttonStyle(.secondary)
                    .disabled(!hasHistory || model.historyLoadError != nil)

                    Button {
                        prepareExport(encrypted: true)
                    } label: {
                        Label("Encrypted backup", systemImage: "lock.doc")
                            .font(.caption)
                    }
                    .buttonStyle(.secondary)
                    .disabled(!hasHistory || model.historyLoadError != nil)

                    importButton
                }

                if model.historyLoadError != nil {
                    Text(
                        "Export and import are off while your saved workouts cannot be read, "
                            + "since a backup made now would leave them out."
                    )
                    .font(.caption2)
                    .foregroundStyle(Theme.inkMuted.resolve(scheme))
                    .fixedSize(horizontal: false, vertical: true)
                } else if model.settingsUnreadable, hasHistory {
                    Text(
                        "Some of your saved settings could not be read, so a backup made now "
                            + "holds the ones in use instead."
                    )
                    .font(.caption2)
                    .foregroundStyle(Theme.inkMuted.resolve(scheme))
                    .fixedSize(horizontal: false, vertical: true)
                } else if !hasHistory {
                    Text("Nothing to export yet.")
                        .font(.caption2)
                        .foregroundStyle(Theme.inkMuted.resolve(scheme))
                }
            }

            // Confirmation, because import changes history. Showing the plan first is
            // the difference between "trust me" and "here is exactly what will happen".
            if lockedBackup != nil {
                recoveryEntry
            }

            if let pending = pendingImport {
                importConfirmation(pending)
            }

            if !restoreOnly { recoveryKeySection }

            if let message {
                Text(message)
                    .font(.caption2)
                    .foregroundStyle(isError ? Theme.statusCritical : Theme.statusGood)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .card(padding: 12)
        .disabled(isApplyingImport)
        .fileExporter(
            isPresented: $isExporting,
            document: exportDocument,
            contentType: exportType,
            defaultFilename: exportFilename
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
            allowedContentTypes: [.json, .bodvodBackup],
            allowsMultipleSelection: false
        ) { result in
            handlePicked(result)
        }
    }

    private var importButton: some View {
        Button {
            isImporting = true
        } label: {
            Label(restoreOnly ? "Choose file" : "Import", systemImage: "square.and.arrow.down")
                .font(.caption)
        }
        .buttonStyle(.secondary)
        .disabled(!model.hasLoaded || model.historyLoadError != nil || model.storageUnavailableReason != nil)
    }

    // MARK: Export

    private func prepareExport(encrypted: Bool) {
        do {
            let data = try DataTransfer.export(
                profile: model.profile,
                recovery: model.recovery,
                sessions: model.sessions,
                exportedAt: model.asOf
            )
            let name = DataTransfer.suggestedFileName(for: model.asOf)
            if encrypted {
                // The same JSON, sealed — opening a backup yields exactly the plain export.
                exportDocument = ExportDocument(data: try keys.seal(data))
                exportType = .bodvodBackup
                exportFilename = name.replacingOccurrences(of: ".json", with: ".bodvod")
            } else {
                exportDocument = ExportDocument(data: data)
                exportType = .json
                exportFilename = name
            }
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
            pendingImport = nil
            lockedBackup = nil
            keyToAdopt = nil

            // Picked files are security-scoped on iOS: outside the app's own container,
            // reading without claiming access simply fails.
            let isScoped = url.startAccessingSecurityScopedResource()
            defer { if isScoped { url.stopAccessingSecurityScopedResource() } }

            // Size before reading, so a huge file is refused without being loaded.
            let limit = max(ExportArchive.maximumBytes, EncryptedArchive.maximumBytes)
            if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
               size > limit
            {
                report(
                    ArchiveError.tooLarge(bytes: size, limit: ExportArchive.maximumBytes)
                        .description,
                    isError: true
                )
                return
            }

            let data: Data
            do {
                data = try Data(contentsOf: url)
            } catch {
                report("Could not read that file: \(error.localizedDescription)", isError: true)
                return
            }

            if EncryptedArchive.isArchive(data) {
                openBackup(data, recoveryKey: nil)
            } else {
                stage(data)
            }
        }
    }

    /// Validate a plain export and show what importing it would do. Validation happens
    /// here, before anything is offered to the user and long before anything is written.
    private func stage(_ json: Data) {
        do {
            let archive = try DataTransfer.archive(from: json)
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

    /// Open an encrypted backup with this device's key, or with a recovery key.
    private func openBackup(_ data: Data, recoveryKey: String?) {
        do {
            let json = try keys.open(data, recoveryKey: recoveryKey)
            lockedBackup = nil
            recoveryInput = ""
            // A new phone has no key of its own yet. Adopting the one that opened the
            // backup means the recovery key already written down keeps working for
            // every backup this phone makes from now on.
            if let recoveryKey, (try? keys.hasKey()) == false {
                keyToAdopt = recoveryKey
            }
            stage(json)
        } catch let error as EncryptedArchiveError {
            switch error {
            case .wrongKeyOrTampered, .noKeyOnThisDevice:
                lockedBackup = data
                report(
                    recoveryKey == nil
                        ? error.description
                        : "That recovery key does not open this backup, or the file has "
                            + "been changed since it was made.",
                    isError: true
                )
            case .invalidRecoveryKey:
                lockedBackup = data
                report(error.description, isError: true)
            default:
                lockedBackup = nil
                report(error.description, isError: true)
            }
        } catch {
            report("Could not open that backup: \(error)", isError: true)
        }
    }

    private var recoveryEntry: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Enter the recovery key")
                .scaledFont(12, weight: .semibold)
                .foregroundStyle(Theme.inkPrimary.resolve(scheme))
            Text(
                "This backup was sealed with another device's key. Its recovery key — the "
                    + "one you wrote down on that device — opens it here."
            )
            .font(.caption2)
            .foregroundStyle(Theme.inkSecondary.resolve(scheme))
            .fixedSize(horizontal: false, vertical: true)

            TextField("XXXXX-XXXXX-XXXXX-…", text: $recoveryInput, axis: .vertical)
                .font(.system(.caption, design: .monospaced))
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.characters)
                #endif
                .textFieldStyle(.roundedBorder)

            HStack(spacing: 8) {
                Button("Open backup") {
                    if let data = lockedBackup {
                        openBackup(data, recoveryKey: recoveryInput)
                    }
                }
                .buttonStyle(.primaryCompact)
                .disabled(recoveryInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                Button("Cancel") {
                    lockedBackup = nil
                    recoveryInput = ""
                    message = nil
                }
                .buttonStyle(.secondary)
            }
        }
        .padding(10)
        .background(Theme.surfaceRaised.resolve(scheme))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    /// The recovery key, shown only after the device owner authenticates.
    private var recoveryKeySection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Backup recovery key")
                .scaledFont(12, weight: .semibold)
                .foregroundStyle(Theme.inkPrimary.resolve(scheme))
            Text(
                "Encrypted backups are sealed with a key that never leaves this device. To "
                    + "open one anywhere else — a new phone, or after a reset — you need its "
                    + "recovery key. Write it down and keep it safe: anyone with the key and "
                    + "a backup can read it, and without the key nobody can, including you."
            )
            .font(.caption2)
            .foregroundStyle(Theme.inkMuted.resolve(scheme))
            .fixedSize(horizontal: false, vertical: true)

            if let key = shownRecoveryKey {
                RecoveryKeyText(key: key) { shownRecoveryKey = nil }
            } else {
                Button {
                    Task { await revealRecoveryKey() }
                } label: {
                    Label("Show recovery key", systemImage: "key")
                        .font(.caption)
                }
                .buttonStyle(.secondary)
            }
        }
        .padding(.top, 4)
    }

    private func revealRecoveryKey() async {
        if let failure = await DeviceOwnerAuthentication.authenticate(
            reason: "Show your backup recovery key", allowWithoutPasscode: true
        ) {
            report(failure, isError: true)
            return
        }
        do {
            shownRecoveryKey = try keys.recoveryKey()
        } catch {
            report("Could not read the backup key: \(error)", isError: true)
        }
    }

    private func importConfirmation(
        _ pending: (archive: ExportArchive, plan: DataTransfer.MergePlan)
    ) -> some View {
        var currentProfile = model.profile
        currentProfile.health = nil
        let incoming = pending.archive.mergingLifestyle(from: currentProfile).profile
        let changesJournal = incoming.lifestyleEntries != currentProfile.lifestyleEntries
        currentProfile.lifestyleEntries = incoming.lifestyleEntries
        let changesProfile = incoming != currentProfile || model.isProfileUnreadable
        let changesRecovery = pending.archive.recovery != model.recovery || model.isRecoveryUnreadable
        let hasChanges = !pending.plan.isEmpty || changesProfile || changesRecovery || changesJournal
        return VStack(alignment: .leading, spacing: 6) {
            Text("Import this file?")
                .scaledFont(12, weight: .semibold)
                .foregroundStyle(Theme.inkPrimary.resolve(scheme))

            if !hasChanges {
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
                    if changesJournal {
                        let days = incoming.lifestyleEntries.count
                        line("Lifestyle log", "\(days) day\(days == 1 ? "" : "s") after import")
                    }
                    if changesProfile { line("Training profile", "Restored from backup") }
                    if changesRecovery { line("Recovery settings", "Restored from backup") }
                }
                Text(changesJournal
                    ? "The backup replaces matching log days. The latest \(LifestyleEntry.retentionDays) entries are kept. Workouts missing from the file stay on this device."
                    : "Workouts and log days missing from the file stay on this device.")
                .font(.caption2)
                .foregroundStyle(Theme.inkMuted.resolve(scheme))
                .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 8) {
                Button(isApplyingImport ? "Importing…" : "Import") {
                    Task { await apply(pending.archive) }
                }
                .buttonStyle(.primaryCompact)
                .disabled(!hasChanges || isApplyingImport)

                Button("Cancel") {
                    pendingImport = nil
                    keyToAdopt = nil
                }
                .buttonStyle(.secondary)
                .disabled(isApplyingImport)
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
        guard !isApplyingImport else { return }
        isApplyingImport = true
        defer { isApplyingImport = false }
        let count: Int
        let changesJournal = archive.mergingLifestyle(from: model.profile).profile.lifestyleEntries
            != model.profile.lifestyleEntries
        do {
            count = try await model.importArchive(archive)
        } catch {
            report("Import failed. Your saved data is unchanged. Try again.", isError: true)
            return
        }
        pendingImport = nil

        var summary: String
        if count > 0 {
            summary = "Imported \(count) session\(count == 1 ? "" : "s")."
            if changesJournal { summary += " Restored your lifestyle log." }
        } else {
            summary = changesJournal ? "Restored your lifestyle log." : "Restored your settings."
        }
        if let key = keyToAdopt {
            keyToAdopt = nil
            if (try? keys.adopt(recoveryKey: key)) != nil {
                summary += " This device now uses the same recovery key for its backups."
            }
        }
        report(summary, isError: false)
        onRestored?()
    }

    private func report(_ text: String, isError: Bool) {
        message = text
        self.isError = isError
    }
}
