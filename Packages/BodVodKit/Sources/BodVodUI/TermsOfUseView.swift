import SwiftUI

/// The terms of use, readable in the app without a network connection.
///
/// They add to Apple's standard app licence rather than replacing it. This is the
/// same text as `TERMS.md` at the repository root; change both together.
struct TermsOfUseView: View {
    static let effectiveDate = "October 18, 2026"

    private let sections: [LegalSection] = [
        LegalSection(title: "About these terms", paragraphs: [
            "BodVod is made by Mohd Talha, an individual developer. When you get BodVod "
                + "from the App Store, Apple's standard licence for apps (the Licensed "
                + "Application End User License Agreement) applies. These terms add a few "
                + "points about BodVod. Where the two differ, Apple's licence applies.",
        ]),
        LegalSection(title: "Using BodVod", paragraphs: [
            "BodVod is free to use for your own training. Please don't copy, resell, or "
                + "redistribute the app or its content.",
        ]),
        LegalSection(title: "Health and safety", paragraphs: [
            "BodVod suggests workouts and weights, and estimates recovery from what you "
                + "log. It is not a medical device and is not medical advice, and it "
                + "doesn't know about your health.",
            "Speak to a doctor or another qualified professional before you start if you "
                + "have a health condition, an injury, are pregnant, or are unsure whether "
                + "training suits you. Warm up, use weights you can control, and stop if "
                + "you feel pain, dizziness, or shortness of breath. You choose what you "
                + "lift and how, and you are responsible for your own training and "
                + "equipment.",
        ]),
        LegalSection(title: "Your data", paragraphs: [
            "Your data stays on your phone, as the privacy policy explains. The developer "
                + "has no copy, so it can't be recovered if your phone is lost or the app "
                + "is deleted. Use BodVod's export or encrypted backup if you want to keep "
                + "a copy.",
        ]),
        LegalSection(title: "Tips", paragraphs: [
            "Tips are optional, unlock nothing, and don't change how the app works. They "
                + "are App Store purchases, so Apple handles payment, receipts, and "
                + "refunds. You can ask Apple for a refund at reportaproblem.apple.com.",
        ]),
        LegalSection(title: "Exercise pictures and other content", paragraphs: [
            "Exercise pictures come from RepDB (repdb.co) and are used under its licence. "
                + "Theme and character names in BodVod are original.",
        ]),
        LegalSection(
            title: "YouTube videos",
            paragraphs: [
                "Some form guides show videos from YouTube in YouTube's own player. By "
                    + "playing them, you agree to the YouTube Terms of Service.",
                "Videos are picked to match each exercise, but they belong to their "
                    + "creators and BodVod doesn't control them. If a video shows "
                    + "something different from the written steps, follow the steps and "
                    + "your own judgement. A video may also stop being available at any "
                    + "time.",
            ],
            links: [
                LegalLink(
                    title: "YouTube Terms of Service",
                    url: URL(string: "https://www.youtube.com/t/terms")!
                ),
            ]
        ),
        LegalSection(title: "Changes to the app", paragraphs: [
            "BodVod is provided as it is. Features may change, and the developer may stop "
                + "updating the app. Effort goes into getting suggestions and numbers "
                + "right, but they are estimates and may contain mistakes.",
        ]),
        LegalSection(title: "Liability", paragraphs: [
            "To the extent the law allows, the developer is not liable for loss or harm "
                + "that comes from how you use BodVod's suggestions. Nothing in these terms "
                + "limits liability that the law does not allow to be limited, such as for "
                + "death or personal injury caused by negligence, or for fraud. Nothing in "
                + "these terms takes away rights you have under the consumer laws of the "
                + "country you live in.",
        ]),
        LegalSection(title: "Changes and contact", paragraphs: [
            "If these terms change, the new version will appear here with a new effective "
                + "date. Email Mohd Talha at mohdtalha@oddlybuilt.net, or use the support "
                + "link on BodVod's App Store page.",
        ]),
    ]

    var body: some View {
        LegalPage(effectiveDate: Self.effectiveDate, sections: sections)
    }
}
