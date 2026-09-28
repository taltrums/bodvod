import BodVodCore
import SwiftUI

/// Setting up a workout that already happened: when it was, how long it took, and
/// what to call it. The exercises and sets are then entered like Build my own.
struct PastWorkoutSheet: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss
    @Bindable var model: AppModel

    @State private var startedAt: Date
    @State private var minutes = 60
    @State private var title = ""

    init(model: AppModel) {
        self.model = model
        // A couple of hours ago: most people write it down the same day.
        _startedAt = State(initialValue: model.asOf.addingTimeInterval(-2 * 3600))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.gutter) {
                    Text(
                        "For a session you did without the app. Say when it was, then add the "
                            + "exercises and tick off the sets you did. Suggested weights come "
                            + "from what you had logged before that day, and it counts toward "
                            + "your records, recovery, and volume like any other workout."
                    )
                    .font(.caption)
                    .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                    .fixedSize(horizontal: false, vertical: true)

                    VStack(alignment: .leading, spacing: 10) {
                        DatePicker(
                            "Started",
                            selection: $startedAt,
                            in: ...model.asOf,
                            displayedComponents: [.date, .hourAndMinute]
                        )
                        .font(.caption)

                        HStack {
                            Text("Lasted")
                                .font(.caption)
                                .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                            Spacer()
                            Stepper(value: $minutes, in: AppModel.pastWorkoutMinutesRange, step: 5) {
                                Text("\(minutes) min")
                                    .font(.caption)
                                    .monospacedDigit()
                                    .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                            }
                            .fixedSize()
                        }

                        TextField("Name (optional)", text: $title)
                            .textFieldStyle(.roundedBorder)
                            .font(.caption)
                    }
                    .card(padding: 12)

                    Button {
                        model.startPastWorkout(at: startedAt, minutes: minutes, title: title)
                        dismiss()
                    } label: {
                        Label("Start logging", systemImage: "square.and.pencil")
                            .font(.system(size: 13, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.activeSession != nil)

                    if model.activeSession != nil {
                        Text("Finish or discard the workout in progress first.")
                            .font(.caption2)
                            .foregroundStyle(Theme.inkMuted.resolve(scheme))
                    }
                }
                .padding(Theme.gutter)
            }
            .background(Theme.plane.resolve(scheme))
            .navigationTitle("Log a past workout")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 380)
        #endif
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}
