import SwiftUI

/// The privacy policy, readable in the app without a network connection.
///
/// The App Store asks for the policy to be easy to find inside the app, not only on
/// a web page. This is the same text as `PRIVACY.md` at the repository root; change
/// both together.
struct PrivacyPolicyView: View {
    static let effectiveDate = "December 18, 2026"

    private let sections: [LegalSection] = [
        LegalSection(title: "The short version", paragraphs: [
            "BodVod is a workout tracker made by Mohd Talha, an individual developer. "
                + "It has no account and no server. Your workouts, profile, and settings "
                + "are stored on your phone. You can choose to sync a workout with a Garmin watch. "
                + "The app has no analytics, advertising, or tracking of its own, and "
                + "does not access contacts or location. The developer cannot see your "
                + "data. Some exercise guides link to videos you can open on YouTube.",
        ]),
        LegalSection(title: "Data stored on your device", paragraphs: [
            "BodVod stores workout sessions, routines, exercise settings, check-ins, "
                + "notes, profile answers, your training schedule, and app settings in "
                + "the app's own storage on your phone. Profile answers include your age, gender, bodyweight, "
                + "goal, experience, the equipment you have, body parts you trained "
                + "recently, lifts and weights you already use, and any injuries or "
                + "limits you add. They are used on the phone to choose exercises and "
                + "set starting weights. iOS encrypts this storage while the phone is "
                + "locked.",
            "If you use the lifestyle log, BodVod saves your habit answers, custom habit "
                + "names, notes, and manually entered sleep times in your profile on this "
                + "phone. BodVod can use the sleep times you enter to suggest how ready you "
                + "are to train, even with Apple Health off. Your own check-in takes priority.",
        ]),
        LegalSection(title: "Garmin watches", paragraphs: [
            "Garmin sync is optional. If you choose a watch in Garmin Connect, BodVod "
                + "remembers its device identifier and name on this iPhone. Send to Garmin "
                + "transfers the workout title, exercise names, set targets, units, rest times and "
                + "workout identifier to the watch over Bluetooth. The watch returns the sets you "
                + "log, times and effort ratings. BodVod clears its watch copy after the phone "
                + "confirms saving or you discard it.",
            "The watch can also save a strength activity with heart rate to Garmin. That "
                + "activity can sync to Garmin Connect under your Garmin settings. Forget watch "
                + "removes the pairing from BodVod. Deleting a workout in BodVod does not delete "
                + "the activity in Garmin Connect.",
        ]),
        LegalSection(title: "Apple Health", paragraphs: [
            "Apple Health is optional and off until you turn it on. BodVod reads the types "
                + "you allow from Apple Health on your device. These can include sleep, heart "
                + "rate variability, resting heart rate, steps, and workouts, including what "
                + "Apple Watch, Google Health (Fitbit and Pixel Watch), Garmin Connect, "
                + "WHOOP, or other apps have shared there.",
            "BodVod can show up to 30 days of sleep duration and stages when available. "
                + "It can compare the habits you log with the following night's sleep and "
                + "heart rate variability, and with the next day's resting heart rate and "
                + "check-in. BodVod keeps Apple Health readings and these comparisons in "
                + "memory only. It leaves them out of its saved profile, exports, and backups.",
            "BodVod also uses readings to adjust the day's plan and counts your steps toward "
                + "coins for unlocking characters. The Today screen can point out a detected "
                + "strength workout and open the manual logger, where you enter the workout "
                + "details yourself. BodVod keeps your Health preferences and the day step "
                + "coins started counting.",
            "BodVod writes to Apple Health only if you turn on Save workouts to Apple "
                + "Health. It then saves workouts finished on the phone as Strength Training with "
                + "start and end times. BodVod skips this step for Garmin workouts to avoid "
                + "duplicates. Other apps you let read "
                + "workouts from Apple Health can then see those. You can remove BodVod's "
                + "access in the Health app under Sharing, then Apps.",
        ]),
        LegalSection(
            title: "Exercise videos from YouTube",
            paragraphs: [
                "Some form guides link to YouTube. If you tap the link, your browser or the "
                    + "YouTube app opens the video. Google handles that visit under its own "
                    + "privacy policy. The link contains the video ID.",
            ],
            links: [
                LegalLink(
                    title: "Google Privacy Policy",
                    url: URL(string: "https://policies.google.com/privacy")!
                ),
            ]
        ),
        LegalSection(title: "On-device suggestions", paragraphs: [
            "On iPhones with Apple Intelligence turned on, BodVod can ask Apple's "
                + "on-device model to choose between a few exercises. It gives the model "
                + "your goal, experience, age range, today's check-in and note, and "
                + "recent exercises. Your gender and bodyweight are not given to it. "
                + "This runs on the phone, and BodVod sends none of it anywhere.",
            "The Ask BodVod chat uses the same on-device model. With each "
                + "question it gives the model your goal, experience, age range, "
                + "training days and length, today's check-in, today's suggested "
                + "workout, your last few workouts, which muscles look tired or short "
                + "of their weekly sets, and recent records. Your gender and "
                + "bodyweight are not given to it. Answers are worked out on the "
                + "phone, nothing you type is sent anywhere, and the chat is "
                + "forgotten when you close it. On iPhones without Apple "
                + "Intelligence, the chat answers from a guide built into the app "
                + "instead, using the same data, and nothing leaves the phone either.",
        ]),
        LegalSection(title: "Notifications", paragraphs: [
            "Rest timer alerts, and the schedule's reminders if you turn them on, are "
                + "scheduled on the phone. The reminders show only a time and a short "
                + "message, such as asking whether you're training today or suggesting "
                + "a meal before a session. When you answer one with its buttons, the "
                + "answer is kept on the phone until BodVod writes it into your "
                + "schedule. Nothing about notifications is sent anywhere.",
        ]),
        LegalSection(title: "Workout audio", paragraphs: [
            "Spoken workout prompts are optional. BodVod uses iOS speech synthesis to read "
                + "exercise names, reps, weights and rest cues through connected earphones, "
                + "headphones or audio glasses, wired or Bluetooth, never the phone's "
                + "speaker. Prompts play "
                + "while BodVod is open and unlocked. The audio setting is saved on this phone.",
            "Logging sets by voice is optional and off until you turn it on. BodVod "
                + "listens only after you tap Say a set, through the iPhone's microphone or"
                + " one in connected earphones, headphones or glasses, and stops when you "
                + "pause. Speech is turned into text on this iPhone by Apple's speech "
                + "recognition, set to work only on the device; if your iPhone can't do "
                + "that, voice logging stays off. The audio is not recorded or saved, and "
                + "the text is used only to fill in the set, then discarded. The set is "
                + "saved like any set you log by tapping. You can also log a set by "
                + "asking Siri. Siri's listening is covered by Apple's privacy policy, "
                + "and BodVod gets only the words, used the same way.",
        ]),
        LegalSection(title: "Camera, photos, and sharing a workout", paragraphs: [
            "Sharing a workout is optional. The share card or video is made on the "
                + "device and shows workout facts only: the exercises, sets, volume, "
                + "time, and records, never your bodyweight, readiness, or notes. It "
                + "goes only where you send it through the share sheet.",
            "BodVod asks for the camera, and for the microphone when filming, only "
                + "when you choose to take a photo or record a video for a share. Photos "
                + "and videos you pick come through the system picker, so BodVod sees "
                + "only the ones you choose. Pictures and videos are used to make the "
                + "share, are not added to your history or backups, and their working "
                + "copies are removed when the next share begins or when you delete "
                + "your data.",
        ]),
        LegalSection(title: "Tips", paragraphs: [
            "The tip jar is optional. Opening it asks the App Store for the tips' "
                + "prices, and leaving a tip is a normal App Store purchase made with "
                + "your Apple Account; Apple's privacy policy applies to it. BodVod sees "
                + "only whether the tip went through, and stores nothing about it. The "
                + "one-time offer after a workout is timed on your phone from the "
                + "install date and your workout count.",
        ]),
        LegalSection(title: "Backups, exports, and files", paragraphs: [
            "BodVod does not sync your data to a BodVod cloud service. Your device's "
                + "own iCloud or computer backup may include app data; that is "
                + "controlled by your device settings and Apple. Import and export "
                + "happen only when you choose a file or destination, and you choose "
                + "where an export goes.",
            "JSON exports and encrypted BodVod backups include the lifestyle entries you "
                + "saved in your profile, including sleep times you entered yourself.",
        ]),
        LegalSection(title: "Retention and deletion", paragraphs: [
            "BodVod keeps your 400 most recent daily lifestyle entries. You can edit or "
                + "delete individual entries in the log. Deleting all workouts and routines "
                + "in Settings keeps your profile, including your lifestyle log.",
            "Deleting the app removes everything BodVod stored on the phone. "
                + "Export your workout history before deleting the app if you "
                + "want to keep a copy. Routines are stored separately on the phone. Files "
                + "you export stay at the destination you chose until you delete them. "
                + "Data in a device backup may remain there according to your backup "
                + "provider's settings.",
        ]),
        LegalSection(title: "Your rights", paragraphs: [
            "You can see, change, export, and delete your data in the app at any time. "
                + "Because the developer does not receive any of it, the developer has no "
                + "copy to provide, correct or erase.",
            "European Economic Area, United Kingdom, and Switzerland: your data is "
                + "handled on your own device and under your control. BodVod reads "
                + "Apple Health only after you turn it on and allow it, and you can "
                + "withdraw that at any time. Playing a YouTube video is also your "
                + "choice, and Google is responsible for what it receives when you do. "
                + "You can contact the developer with "
                + "questions, and you have the right to complain to your local data "
                + "protection authority.",
            "United States: BodVod does not sell or share personal information, does "
                + "not use it for targeted advertising or profiling, and does not "
                + "collect, share, or sell consumer health data as defined by state "
                + "laws such as Washington's My Health My Data Act or Nevada's consumer "
                + "health data law. Apple Health readings stay on your phone. You choose whether to transfer workouts to Garmin.",
            "Other countries: the same applies wherever you use BodVod. Nothing is "
                + "collected by the developer. Garmin sync is optional. "
                + "Playing a YouTube video works the same way everywhere.",
        ]),
        LegalSection(title: "Children", paragraphs: [
            "BodVod is not made for children under 13. It does not collect personal "
                + "information from anyone. The age you give is used on the phone to "
                + "choose suitable exercises.",
        ]),
        LegalSection(title: "Health information", paragraphs: [
            "BodVod suggests workouts and estimates recovery from what you log. It is "
                + "not a medical device and is not medical advice, and the optional "
                + "meal reminder is a general suggestion about timing, not nutrition "
                + "advice. Training carries a "
                + "risk of injury, so speak to a qualified professional if you have a "
                + "health condition or are unsure whether an exercise suits you.",
        ]),
        LegalSection(title: "Changes and contact", paragraphs: [
            "If this policy changes, the new version will appear here with a new "
                + "effective date. For privacy questions, email Mohd Talha at "
                + "mohdtalha@oddlybuilt.net, or use the support link on BodVod's App "
                + "Store page.",
        ]),
    ]

    var body: some View {
        LegalPage(effectiveDate: Self.effectiveDate, sections: sections)
    }
}

/// One headed section of the privacy policy or the terms of use.
struct LegalSection: Identifiable {
    let title: String
    let paragraphs: [String]
    var links: [LegalLink] = []
    var id: String { title }
}

/// A web page a legal section points to, such as another company's policy.
struct LegalLink: Identifiable {
    let title: String
    let url: URL
    var id: String { title }
}

/// A legal text shown as plain cards, one per section, readable offline.
struct LegalPage: View {
    @Environment(\.colorScheme) private var scheme

    let effectiveDate: String
    let sections: [LegalSection]

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.gutter) {
            Text("Effective \(effectiveDate)")
                .font(.caption)
                .foregroundStyle(Theme.inkMuted.resolve(scheme))

            ForEach(sections) { section in
                VStack(alignment: .leading, spacing: 8) {
                    Text(section.title)
                        .font(Theme.headline)
                        .foregroundStyle(Theme.inkPrimary.resolve(scheme))
                        .accessibilityAddTraits(.isHeader)
                    ForEach(section.paragraphs, id: \.self) { paragraph in
                        Text(paragraph)
                            .font(Theme.body)
                            .foregroundStyle(Theme.inkSecondary.resolve(scheme))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(section.links) { link in
                        Link(link.title, destination: link.url)
                            .font(Theme.body)
                            .foregroundStyle(Theme.accentInk.resolve(scheme))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .card(padding: 12)
            }
        }
    }
}
