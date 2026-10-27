# Workout scheduling and pre-workout reminders

**Research date:** 28 October 2026

**Purpose:** Recommend a first version of a workout calendar, meal and workout reminders, and a daily planning prompt for BodVod.

## Recommendation

Build an optional, in-app workout calendar. A scheduled session has a date, start time, and optional note or focus. A calendar month/week view opens a selected day's agenda, where a user can add, reschedule, or remove a session. Keep appointments in BodVod's local storage; don't read or write Apple Calendar in the first version.

For each scheduled workout, offer two local reminders:

- **2 hours before:** “Time for a pre-workout meal with carbs and protein.” Treat this as a gentle cue, not a dietary prescription. Let people turn the meal reminder off.
- **30 minutes before:** “Your workout starts in 30 minutes.”

Ask once each day whether the user plans to train. Default to an **evening-before** prompt so they can choose a day and time for tomorrow. Offer a **morning-of** option for people who prefer planning that day. Ask for a morning/evening workout preference and use it to suggest a session time; keep the time editable. Do not repeat the question when a session is already scheduled for that day.

Notifications should be optional and handled by iOS local notifications. Ask for authorization in context when the user enables reminders, check the current permission before scheduling, and remove/reschedule notices when an appointment changes or is deleted. If a reminder time has already passed when a workout is scheduled, only schedule the remaining future reminder.

## Why this design

### Food timing

The International Society of Sports Nutrition's nutrient-timing position stand discusses carbohydrate-rich meals in the hours before longer, higher-intensity exercise. It also notes that evidence on exact timing and performance is mixed. A 2-hour cue is a useful point for the requested schedule, but people's meal size, digestion, and workout needs differ. The app should invite a meal with carbohydrates and protein without prescribing portions or implying that everyone needs to eat before every session.

The 30-minute notice should be a separate workout-start reminder, rather than a second food prompt. This gives the user the two clear cues they asked for and avoids suggesting a full meal immediately before training.

### Planning behavior

A systematic review and meta-analysis of randomized trials found that implementation-intention planning can improve physical-activity behavior. The practical pattern is to make a specific plan—when and where—rather than only asking whether someone has a general goal. BodVod can make the question actionable by offering “Plan a workout,” “Choose a time,” and “Not tomorrow” actions, then writing the answer directly into the calendar.

### iOS notifications and calendar privacy

Apple's UserNotifications framework supports date-based local notifications using `UNCalendarNotificationTrigger`. Apple advises checking authorization before scheduling and removing pending requests that no longer match the user's plan. These notices are scheduled on-device and don't require a server.

An in-app calendar does not need access to a person's Apple Calendar. EventKit full access would expose the user's calendar data; if calendar export is added later, Apple supports presenting an event editor so the person chooses whether to save an event without BodVod reading their calendar. Keep that as a separate, explicit option.

### Other fitness apps

Sweat's Planner lets people schedule workouts by date and time and says workout reminders depend on a scheduled time. WorkoutLive combines workout calendar scheduling with meal and other wellness reminders. These examples support keeping a planned session's time as the source for its reminders and making scheduling and reminders available together. BodVod can keep the flow smaller by starting with workout entries and the two requested notices.

## Fit with BodVod today

BodVod already has an optional weekly workout reminder in Settings (`WorkoutReminderSchedule`) and local notification infrastructure for rest alerts (`RestAlerts`). It suggests reminder weekdays based on training days per week. Today shows a generated workout plan, but there is no saved future appointment or calendar. The calendar should store the appointment separately from the generated daily suggestion, so scheduling does not change the training engine or imply that a suggested workout is locked in.

## Suggested first release

1. Add a **Schedule** destination with month navigation, selected-day agenda, and a clear “Plan a workout” action.
2. Save a workout appointment locally with date/time and optional focus/note. Support moving or deleting it.
3. Add independent toggles for the 2-hour meal and 30-minute workout notices; keep both off until the user opts in and grants notification permission.
4. Add a daily planning preference: evening-before or morning-of prompt, plus a morning/evening preferred workout period. Provide an in-app prompt and a local notification when the app is not open.
5. Reconcile pending notifications from saved appointments at launch and after edits; use stable identifiers so changed appointments replace stale notices.
6. Keep the existing weekly reminder available until the scheduled-workout flow fully covers its use case, then consolidate settings deliberately.

## Sources

- Jäger et al., “International Society of Sports Nutrition Position Stand: nutrient timing,” *Journal of the International Society of Sports Nutrition* (2017): [full text](https://pmc.ncbi.nlm.nih.gov/articles/PMC5596471/).
- Silva et al., “Impact of implementation intentions on physical activity practice in adults: A systematic review and meta-analysis of randomized clinical trials,” *PLOS ONE* (2018): [article](https://journals.plos.org/plosone/article?id=10.1371/journal.pone.0206294).
- Apple Developer, [Scheduling a notification locally from your app](https://developer.apple.com/documentation/usernotifications/scheduling-a-notification-locally-from-your-app) and [Asking permission to use notifications](https://developer.apple.com/documentation/usernotifications/asking-permission-to-use-notifications).
- Apple Developer, [Accessing Calendar using EventKit and EventKitUI](https://developer.apple.com/documentation/eventkit/accessing-calendar-using-eventkit-and-eventkitui).
- Sweat Support, [How to schedule and track workouts in Planner](https://support.sweat.com/hc/en-us/articles/115006926987-How-do-I-use-the-Planner-to-schedule-and-track-my-workouts).
- WorkoutLive, [Training, health and nutrition across Apple devices](https://workoutlive.app/en/).
