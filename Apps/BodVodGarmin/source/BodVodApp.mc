import Toybox.Activity;
import Toybox.ActivityRecording;
import Toybox.Application;
import Toybox.Attention;
import Toybox.Communications;
import Toybox.Lang;
import Toybox.Sensor;
import Toybox.Time;
import Toybox.WatchUi;

class BodVodApp extends Application.AppBase {
    var workout as Workout;

    function initialize() {
        AppBase.initialize();
        workout = new Workout();
        Communications.registerForPhoneAppMessages(method(:receive));
    }

    function getInitialView() {
        var view = new WorkoutView(workout);
        return [view, new WorkoutInput(view)];
    }

    function receive(msg as Communications.PhoneAppMessage) as Void {
        workout.receive(msg.data);
        WatchUi.requestUpdate();
    }

    function onStop(state) {
        workout.stopRecording(false);
    }
}

class Delivery extends Communications.ConnectionListener {
    function initialize() { ConnectionListener.initialize(); }
    // Bluetooth delivery is not a save receipt. Keep the result for retry.
    function onComplete() {}
    function onError() {}
}

typedef Plan as [String, String, String, String, Array<String>, Array<Array<Number>>];

class Workout {
    var plan as Plan? = null;
    var cursor = 0;
    var rows as Array<Array<Number>> = [];
    var started = 0;
    var ended = 0;
    var rpe = 0;
    var restUntil = 0;
    var recording = null;
    var notice = null;
    var synced = false;
    var fitFailed = false;
    var retryAt = 0;

    function initialize() {
        restore();
    }

    function restore() {
        var saved = Application.Storage.getValue("workout");
        if (saved instanceof Array && saved.size() == 8 && saved[0] instanceof Array && valid(saved[0])) {
            plan = saved[0] as Plan;
            cursor = saved[1];
            rows = saved[2] as Array<Array<Number>>;
            started = saved[3];
            ended = saved[4];
            rpe = saved[5];
            restUntil = saved[6];
            fitFailed = saved[7];
        }
    }

    function persist() {
        try {
            Application.Storage.setValue("workout",
                [plan, cursor, rows, started, ended, rpe, restUntil, fitFailed]);
            return true;
        } catch (ex) {
            notice = "Storage full";
            return false;
        }
    }

    function send(data) {
        try {
            Communications.transmit(data, null, new Delivery());
        } catch (ex) {
            notice = "Retry sync";
        }
    }

    // [BV1.plan, UUID, title, units, names, [entry, set, reps, load x 100, rest, mode, warm][]]
    function valid(data as Array) as Boolean {
        if (data.size() != 6 || !(data[1] instanceof String) || data[1].length() != 36 ||
            !(data[2] instanceof String) || !(data[3] instanceof String) ||
            !(data[4] instanceof Array) || !(data[5] instanceof Array) ||
            data[5].size() < 1 || data[5].size() > 48) { return false; }
        var names = data[4] as Array;
        var steps = data[5] as Array;
        for (var i = 0; i < steps.size(); i++) {
            var step = steps[i];
            if (!(step instanceof Array) || step.size() != 7) { return false; }
            for (var j = 0; j < 7; j++) {
                if (!(step[j] instanceof Number)) { return false; }
            }
            if (step[0] < 0 || step[0] >= names.size() ||
                !(names[step[0]] instanceof String) || step[2] < 1 || step[2] > 999 ||
                step[4] < 0 || step[4] > 3600) { return false; }
        }
        return true;
    }

    function receive(data as Communications.TransmitType) as Void {
        if (!(data instanceof Array) || data.size() < 2 || !(data[0] instanceof String)) { return; }
        if (data[0].equals("BV1.saved") && ended > 0 && plan[1].equals(data[1])) {
            clear(true);
        } else if (data[0].equals("BV1.plan") && valid(data)) {
            if (plan != null) {
                if (!plan[1].equals(data[1])) {
                    send(["BV1.busy", data[1]]);
                    return;
                }
                if (ended > 0) { sync(); return; }
            } else {
                plan = data as Plan;
                synced = false;
                notice = null;
                if (!persist()) { plan = null; return; }
            }
            send(["BV1.ready", plan[1]]);
        }
    }

    function clear(saved) {
        Application.Storage.deleteValue("workout");
        plan = null;
        cursor = 0; started = 0; ended = 0; rpe = 0; restUntil = 0; retryAt = 0;
        rows = [];
        notice = null;
        synced = saved;
        fitFailed = false;
    }

    function begin() {
        if (started == 0) {
            started = Time.now().value();
        } else {
            // A restarted app can restore sets but cannot reopen the previous FIT session.
            fitFailed = true;
            notice = "FIT restarted";
        }
        try {
            Sensor.setEnabledSensors([Sensor.SENSOR_HEARTRATE]);
            recording = ActivityRecording.createSession({
                :name => "BodVod", :sport => Activity.SPORT_TRAINING,
                :subSport => Activity.SUB_SPORT_STRENGTH_TRAINING
            });
            if (!recording.start()) { recording = null; }
        } catch (ex) {
            recording = null;
        }
        if (recording == null) { fitFailed = true; notice = "No FIT recording"; }
        persist();
    }

    function stopRecording(save) {
        if (recording == null) { return; }
        try {
            recording.stop();
            if (save) {
                if (!recording.save()) { fitFailed = true; }
            } else {
                recording.discard();
            }
        } catch (ex) {
            fitFailed = true;
        }
        recording = null;
    }

    function hasWork() {
        for (var i = 0; i < rows.size(); i++) {
            var row = rows[i];
            if (plan[5][row[6]][6] == 0) { return true; }
        }
        return false;
    }

    function logSet(reps, weight, rir) {
        var step = plan[5][cursor];
        var now = Time.now().value();
        // Keep cursor locally for undo, even when some steps were skipped.
        rows.add([step[0], step[1], reps, weight, rir, now, cursor]);
        cursor++;
        if (cursor < plan[5].size() && step[4] > 0) { restUntil = now + step[4]; }
        if (!persist()) { restore(); }
    }

    function undo() {
        if (cursor == 0) { return; }
        restUntil = 0;
        cursor--;
        if (rows.size() > 0 && rows[rows.size()-1][6] == cursor) {
            rows = rows.slice(0, rows.size()-1) as Array<Array<Number>>;
        }
        if (!persist()) { restore(); }
    }

    function finish() {
        ended = Time.now().value();
        restUntil = 0;
        if (!persist()) { ended = 0; return; }
        stopRecording(true);
        persist();
        sync();
    }

    function sync() {
        retryAt = Time.now().value() + 12;
        var logged = [];
        for (var i = 0; i < rows.size(); i++) {
            logged.add(rows[i].slice(0, 6));
        }
        send(["BV1.done", plan[1], started, ended, rpe, logged]);
    }

    function tick() {
        if (restUntil > 0 && Time.now().value() >= restUntil) {
            restUntil = 0;
            if (Attention has :vibrate) {
                Attention.vibrate([new Attention.VibeProfile(75, 400)]);
            }
        }
    }
}
