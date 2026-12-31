import BodVodCore
import SwiftUI

/// The iOS host owns Garmin's binary framework. The shared UI and engine stay
/// buildable on macOS without it.
@MainActor
public protocol GarminTransport: AnyObject {
    func chooseWatch()
    func forgetWatch()
    func sendPlan(_ message: [Any])
}

@MainActor @Observable
public final class GarminLink {
    @ObservationIgnored public weak var transport: (any GarminTransport)?
    public var watch: String?
    public var connected = false
    public var status: String?
    public var sending = false
    var saving = false
    var completed: WorkoutSession?
}

extension AppModel {
    func sendToGarmin() async {
        guard let session = activeSession, let transport = garmin.transport, garmin.connected,
              !garmin.sending, !garmin.saving, !isLoggingPastWorkout else { return }
        guard storageUnavailableReason == nil, historyLoadError == nil, !draftStorageUnavailable else {
            garmin.status = "Restore access to your workout storage before sending."
            return
        }
        let units = garminUnits ?? profile.units
        do {
            let plan = try GarminWorkout(session, units: units, catalog: catalog)
            garmin.sending = true
            garmin.status = "Sending workout…"
            let retry = garminUnits != nil
            garminUnits = units
            await flushDraft()
            guard draftError == nil, activeSession == session, garminUnits != nil else {
                if !retry { garminUnits = nil }
                garmin.sending = false
                garmin.status = "Couldn’t save the workout for sync. Try again."
                return
            }
            transport.sendPlan(plan.message)
        } catch GarminWorkout.Problem.tooLarge {
            garmin.status = "A watch workout can have up to 20 exercises and 48 sets."
        } catch {
            garmin.status = "Send before logging any sets. Each exercise needs a valid set with reps."
        }
    }

    func takeBackFromGarmin() async {
        guard !garmin.saving, !garmin.sending, garminUnits != nil, var session = activeSession else { return }
        // Invalidate late deliveries, including after the user edits and resends.
        session.id = UUID()
        garminUnits = nil
        activeSession = session
        carryOn()
        garmin.status = nil
        await flushDraft()
    }

    /// An SDK transfer receipt only confirms Bluetooth delivery. Tell the watch
    /// to release its copy only once the history write has succeeded.
    public func receiveGarmin(_ result: GarminWorkout.Result) async -> Bool {
        guard hasLoaded, !isRestoringArchive, !isDeletingWorkouts, !garmin.saving, historyLoadError == nil,
              storageUnavailableReason == nil else {
            garmin.status = "Open BodVod and retry sync on the watch."
            return false
        }
        if session(id: result.id) != nil { return true }
        guard let units = garminUnits, let draft = activeSession, draft.id == result.id,
              let plan = try? GarminWorkout(draft, units: units, catalog: catalog),
              let logged = try? plan.finished(with: result) else {
            garmin.status = "The watch result doesn’t match the workout on this phone."
            return false
        }
        garmin.saving = true
        defer { garmin.saving = false }
        do {
            try await store.save(session: logged)
        } catch {
            garmin.status = "Couldn’t save to history. Keep the watch copy and retry sync."
            return false
        }
        // Garmin records its own activity. Avoid a second Apple Health copy.
        if followsWallClock, let end = logged.endedAt, end > asOf { asOf = end }
        sessions.append(logged)
        cancelWorkout()
        await flushDraft()
        garmin.completed = logged
        garmin.status = "Saved \(logged.completedSetCount) sets to history."
        return true
    }
}

struct GarminSettings: View {
    let model: AppModel
    private var link: GarminLink { model.garmin }

    var body: some View {
        Label(link.watch ?? "Connect a Garmin watch", systemImage: "applewatch")
            .font(.headline)
        if link.watch != nil {
            Text(link.connected ? "Connected" : "Waiting for Bluetooth")
        }
        Text("Pair your watch in Garmin Connect and install BodVod on the watch. Choose one watch here, then open a workout and tap Send to Garmin before logging your first set.")
        Text("Your workout title, exercise names, sets and rest targets go to the watch over Bluetooth. The watch saves a strength activity that can sync to Garmin Connect. Open both apps to bring logged sets back to BodVod.")
            .font(.callout)
        if let status = link.status { Text(status).font(.callout) }
        Button(link.watch == nil ? "Choose watch in Garmin Connect" : "Change watch") {
            link.transport?.chooseWatch()
        }
        .buttonStyle(.borderedProminent)
        .disabled(link.sending || link.saving || (model.garminUnits != nil && link.watch != nil))
        if link.watch != nil {
            Button("Forget watch", role: .destructive) { link.transport?.forgetWatch() }
                .disabled(model.garminUnits != nil || link.sending || link.saving)
        }
    }
}

struct GarminWorkoutControls: View {
    let model: AppModel
    @State private var confirming = false

    var body: some View {
        let link = model.garmin
        let handedOff = model.garminUnits != nil
        VStack(alignment: .leading, spacing: 10) {
            if handedOff {
                Label(model.activeSession?.title ?? "Workout", systemImage: "applewatch")
                    .font(.headline)
                Text("Log sets on \(link.watch ?? "your Garmin"). When you finish, keep both apps open until the watch shows Saved. Use Sync again on the watch if needed.")
                if link.watch == nil {
                    Button("Reconnect watch") { link.transport?.chooseWatch() }
                }
            }
            Button {
                Task { await model.sendToGarmin() }
            } label: {
                Label(handedOff ? "Resend plan" : "Send to Garmin", systemImage: "applewatch.radiowaves.left.and.right")
            }
            .buttonStyle(.borderedProminent)
            .disabled(!link.connected || link.sending || link.saving)
            if !link.connected { Text("Waiting for your watch to connect.").font(.callout) }
            if let status = link.status { Text(status).font(.callout) }
            if handedOff {
                Button("Return to phone logging") { confirming = true }
                    .disabled(link.saving || link.sending)
                    .confirmationDialog("Stop syncing this workout?", isPresented: $confirming) {
                        Button("Return to phone", role: .destructive) {
                            Task { await model.takeBackFromGarmin() }
                        }
                    } message: {
                        Text("Any sets on the watch will no longer sync. Discard the watch copy first or finish and sync it instead.")
                    }
            }
        }
    }
}
