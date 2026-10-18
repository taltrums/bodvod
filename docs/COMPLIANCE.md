# Market compliance

What BodVod needs to be offered in the EU/EEA, the UK, the US, and other large App
Store markets, what the app and repository already cover, and what has to be done
in App Store Connect or outside the code. Checked on 2026-10-16. This is a working
checklist, not legal advice.

## Why the list is short

BodVod has no account, no server, no analytics or ad SDKs, and no networking code
(see [SECURITY.md](SECURITY.md)). Workouts, profile answers, and settings stay on the
phone, and Apple Health readings are read in memory only. Most privacy laws (GDPR,
UK GDPR, CCPA/CPRA and the other US state laws, Washington's My Health My Data Act,
Nevada SB 370, Canada's PIPEDA, Brazil's LGPD) put their duties on whoever collects
or receives personal data. The developer receives none, so the remaining work is
mostly about saying so clearly and filling in the App Store forms that match.

## Covered in the app and repository

| Requirement | Where it applies | How BodVod meets it |
|---|---|---|
| Privacy policy inside the app (App Store Guideline 5.1.1(i)) | All markets | Settings > App > Privacy policy (`PrivacyPolicyView.swift`), same text as `PRIVACY.md` |
| Terms of use alongside Apple's standard licence | All markets | Settings > App > Terms of use (`TermsOfUseView.swift`), same text as `TERMS.md`: health and safety, tips, liability that keeps local consumer rights |
| Say who is responsible and how to reach them (GDPR Art. 13, UK GDPR) | EU/EEA, UK | Policy names Mohd Talha and points to the App Store support link |
| Explain user rights and the right to complain | EU/EEA, UK | "Your rights" section |
| "We don't sell or share" and consumer health data statement | US states (California, Washington, Nevada, Connecticut and others) | "Your rights" section |
| Children's privacy (COPPA, GDPR Art. 8, UK Children's Code) | US, EU, UK | Age entry starts at 13 (`UserProfile.ageRange`), nothing is collected, policy says the app is not made for under-13s |
| HealthKit rules (Guideline 5.1.3) | All markets | Read-only, opt-in, not stored, not in iCloud, not used for ads; purpose string in the Info.plist build settings |
| Purpose strings for every permission | All markets | Camera, microphone, photo add, Face ID, Health are set in `project.pbxproj` |
| YouTube API Services rules (Developer Policies III.A) | All markets | Privacy policy says the app uses YouTube API Services, links Google's Privacy Policy, and mentions cookies and third-party content; the terms say playing a video means agreeing to YouTube's Terms of Service and link them; nothing loads before the user taps play |
| Privacy manifest (`PrivacyInfo.xcprivacy`) | All markets | No tracking, no collected data types, UserDefaults reason CA92.1. No other required-reason APIs are used (checked for file timestamps, disk space, boot time, keyboards) |
| Not a medical device (EU MDR, UK MDR, US FDA general wellness) | EU, UK, US | Copy describes suggestions and estimates, says it is not medical advice, and makes no diagnosis or treatment claims (`LimitationsNotice`, onboarding, policy). Keep new copy that way |
| Third-party content credit | All markets | RepDB credit in each form guide and the README, licence in `Resources/ExerciseGuides/LICENSE-DATA.md` |
| Tips are optional and unlock nothing (Guideline 3.1.1) | All markets | Consumable in-app purchases; prices come from the App Store in local currency with tax handled by Apple |

## Only Talha can do these

1. **Publish the privacy policy at a public web address.** The repository is
   private, so a GitHub link to `PRIVACY.md` won't open for anyone else. Host the
   same text somewhere public (a GitHub Pages site from a public repo, a Notion
   page, or your own site) and put that address in App Store Connect > App
   Information > Privacy Policy URL.
   Publish `TERMS.md` next to it. Keep Apple's standard licence selected under
   App Information > License Agreement (the default), and add a link to the terms
   at the end of the App Store description.
2. **Set a public support URL with a contact email.** The policy and the EU trader
   rules both point people there. GitHub issues on a private repo won't work.
3. **Declare trader status for the EU (Digital Services Act).** App Store Connect >
   Business > your account > Digital Services Act. Apple removes apps from EU
   storefronts without it. Because the app sells tips, you are likely a trader,
   which means your name, address, phone number, and email are shown on the EU
   App Store page. If you don't want your home address shown, use a business
   address or a virtual office before declaring.
4. **Fill in App Privacy.** App Store Connect > App Privacy. BodVod itself
   collects nothing, but Apple counts data that a third party collects through
   your app, and the embedded YouTube player sends Google the viewer's IP address,
   device details and viewing activity once a video is played. So "Data Not
   Collected" no longer fits. Declare **Identifiers > Device ID** and **Usage Data >
   Product Interaction**, both *not linked* to the user, for **App Functionality**.
   Whether to also tick **Third-Party Advertising** (YouTube can show ads on some
   embedded videos) is your call; ticking it is the cautious answer, but it can
   also mean Apple expects an App Tracking Transparency prompt, so check Apple's
   current guidance before choosing. Apple processes tip purchases, which you don't
   declare as your own collection.
5. **Answer the age rating questions.** Apple's ratings now include 13+, 16+ and
   18+. Answer "no" to the content questions that don't apply and mention that the
   app includes health and fitness topics and in-app purchases. A 13+ rating
   lines up with the in-app age limit, though a lower rating is also defensible.
6. **Answer export compliance.** The app encrypts backups with Apple's CryptoKit
   (AES-GCM), which counts as using encryption. Encryption that only uses
   Apple's operating system frameworks normally qualifies for the exemption, so the
   usual answer is that it uses exempt encryption, with no documents to upload and
   no French declaration. Once you've answered, setting
   `INFOPLIST_KEY_ITSAppUsesNonExemptEncryption = NO` in the build settings saves
   the question on every upload; it is not set yet because it is your declaration
   to make.
7. **Create the three tip products** (`dev.taltrums.bodvod.tip.small/.medium/.large`)
   and sign the Paid Apps agreement with banking and tax forms. Apple is the seller
   to the customer, so it handles VAT/GST, the EU 14-day withdrawal rules, and
   receipts in every market.
8. **Choose storefronts.** Leave out China mainland unless you get an ICP filing
   number, which Apple requires for new apps there. Every other large market needs
   nothing beyond the steps above.
9. **Watch the US app store age laws.** Texas' App Store Accountability Act is in
   effect while it is challenged in court, and Utah (May 2027) and Louisiana (July
   2027) follow. They mostly bind app stores; developers have to use the age and
   parental-consent signals the store passes on (Apple's Declared Age Range API)
   and keep ratings accurate. BodVod has no accounts, sends nothing anywhere, and
   its only purchases already go through Apple's family purchase controls, so
   nothing is needed now. Revisit if Apple asks developers to adopt the API for
   these states, or if the app ever adds accounts, ads, or new kinds of purchase.

## Checked and not needed

- **EU or UK representative (GDPR Art. 27):** only needed when processing EU or UK
  residents' personal data, which the developer doesn't do.
- **Cookie or consent banner (ePrivacy):** the app stores nothing beyond what it
  needs to work and reads Apple Health only with the system permission. YouTube's
  player sets its own cookies, so it stays unloaded until the user taps play, with
  a line next to the button saying the video comes from YouTube and linking
  Google's Privacy Policy. That tap is the consent, so no separate banner is needed.
- **European Accessibility Act:** microenterprises (under 10 people and €2 million
  turnover) are exempt from its service duties. The app already has accessibility
  labels on its controls and pictures, and that's worth keeping up.
- **EU AI Act:** the on-device model only picks between exercises the engine has
  already chosen. That is minimal risk with no extra duties for the app.
- **FTC Health Breach Notification Rule:** the developer holds no health records, so
  there is nothing that could be breached on the developer's side.

## Keep in mind when adding features

Anything that sends data off the phone changes this picture: a server, sync, crash
reporting, analytics, ads, a web image, or an account. If one is ever added, update
the privacy manifest, App Privacy answers, `PRIVACY.md` and `PrivacyPolicyView.swift`
in the same change, and check the GDPR and US state law duties again.
