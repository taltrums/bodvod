import SwiftUI

/// The privacy policy, readable in the app without a network connection.
///
/// The App Store asks for the policy to be easy to find inside the app, not only on
/// a web page. This is the same text as `PRIVACY.md` at the repository root; change
/// both together.
struct PrivacyPolicyView: View {
    static let effectiveDate = "October 28, 2026"

    private let sections: [LegalSection] = [
        LegalSection(title: "The short version", paragraphs: [
            "BodVod is a workout tracker made by Mohd Talha, an individual developer. "
                + "It has no account and no server. Your workouts, profile, and settings "
                + "stay on your phone, and nothing is sent to BodVod or to anyone else. "
                + "The app has no analytics, advertising, or tracking of its own, and "
                + "does not access contacts or location. The developer cannot see your "
                + "data. The one time BodVod goes online for content is when you choose "
                + "to play an exercise video, which comes from YouTube.",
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
        ]),
        LegalSection(title: "Apple Health", paragraphs: [
            "Apple Health is optional and off until you turn it on, in Settings or "
                + "from the one-time invitation. When it is on, BodVod reads sleep, heart "
                + "rate variability, resting heart rate, steps, and workouts from Apple Health on your device, including what "
                + "Apple Watch, Google Health (Fitbit and Pixel Watch), Garmin Connect, "
                + "WHOOP, or other apps have shared there. BodVod uses these readings in "
                + "memory to adjust the day's plan, and counts your steps toward coins for "
                + "unlocking characters. It does not save them, include them "
                + "in exports, send them anywhere, or write anything to Apple Health.",
            "It keeps only whether the setting is on, whether the invitation was shown, "
                + "the day step coins started counting, and the identifiers of workouts "
                + "you have already answered about on the Today screen. You can remove "
                + "BodVod's access at any time in the Health app under Sharing, then Apps.",
        ]),
        LegalSection(
            title: "Exercise videos from YouTube",
            paragraphs: [
                "Some form guides offer a video from YouTube. BodVod uses YouTube API "
                    + "Services to show it. Nothing is loaded from YouTube until you tap "
                    + "to play. When you do, the video is streamed from YouTube in its own "
                    + "player inside the app, and YouTube (Google) receives the "
                    + "information any embedded video sends, such as your IP address, "
                    + "device and browser details, and what you watch. While the video is "
                    + "open, YouTube may place or read cookies or similar technology, and "
                    + "may show content or ads from third parties. BodVod uses YouTube's "
                    + "privacy-enhanced player and clears those cookies when you close "
                    + "the video.",
                "Google handles this under its own privacy policy, not BodVod's. BodVod "
                    + "doesn't send your workouts, profile, or health readings to "
                    + "YouTube, and doesn't receive anything back about you. If you don't "
                    + "play videos, YouTube is never contacted.",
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
        ]),
        LegalSection(title: "Notifications", paragraphs: [
            "Rest timer alerts, and the schedule's reminders if you turn them on, are "
                + "scheduled on the phone. The reminders show only a time and a short "
                + "message, such as asking whether you're training today or suggesting "
                + "a meal before a session. When you answer one with its buttons, the "
                + "answer is kept on the phone until BodVod writes it into your "
                + "schedule. Nothing about notifications is sent anywhere.",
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
        ]),
        LegalSection(title: "Retention and deletion", paragraphs: [
            "Your data stays on the device until you delete it or remove BodVod. "
                + "Settings can delete every saved workout and routine; it asks first, "
                + "and your settings stay. Deleting the app removes everything BodVod "
                + "stored on the phone. Data in a device backup may remain there "
                + "according to your backup provider's settings.",
        ]),
        LegalSection(title: "Your rights", paragraphs: [
            "You can see, change, export, and delete your data in the app at any time. "
                + "Because the developer does not receive any of it, there is no copy "
                + "held elsewhere to ask for, correct, or erase.",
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
                + "health data law. Health-related information stays on your phone.",
            "Other countries: the same applies wherever you use BodVod. Nothing is "
                + "collected by the developer, and your data stays on your device. "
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
