import Toybox.Activity;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.System;
import Toybox.Time;
import Toybox.Timer;
import Toybox.WatchUi;

// BehaviorDelegate maps Start/tap and Up/Down or vertical swipes to the same actions.
class WorkoutInput extends WatchUi.BehaviorDelegate {
    var view;
    function initialize(v) { BehaviorDelegate.initialize(); view = v; }
    function onSelect() { view.selectAction(); WatchUi.requestUpdate(); return true; }
    function onBack() { view.back(); WatchUi.requestUpdate(); return true; }
    function onNextPage() { view.change(1); WatchUi.requestUpdate(); return true; }
    function onPreviousPage() { view.change(-1); WatchUi.requestUpdate(); return true; }
}

class WorkoutView extends WatchUi.View {
    const MINT = 0x66FFBB;
    const AMBER = 0xFFBB33;
    const WHITE = Graphics.COLOR_WHITE;
    const SMALL = Graphics.FONT_XTINY;
    const MEDIUM = Graphics.FONT_SMALL;
    const BIG = Graphics.FONT_MEDIUM;
    var w as Workout;
    var clock = new Timer.Timer();
    var action = 0;
    var edit = null;
    var value = 0;
    var reps = 0;
    var weight = 0;
    var rir = -1;
    var running = false;
    var previousPlan = null;

    function initialize(workout as Workout) {
        View.initialize();
        w = workout;
    }

    function onShow() { clock.start(method(:tick), 1000, true); }
    function onHide() { clock.stop(); }
    function tick() {
        if (running) { w.tick(); }
        WatchUi.requestUpdate();
    }

    function current() as Array<Number>? {
        if (w.plan == null || w.cursor >= w.plan[5].size()) { return null; }
        return w.plan[5][w.cursor] as Array<Number>;
    }

    function reset() {
        action = 0;
        edit = null;
        rir = -1;
        var step = current();
        if (step != null) { reps = step[2]; weight = step[3]; }
    }

    function options() as Array<String> {
        if (w.plan == null) { return ["Exit"]; }
        if (w.ended > 0) { return ["Sync again", "Discard"]; }
        if (!running) { return [w.started > 0 ? "Resume" : "Start", "Discard"]; }
        var choices = [] as Array<String>;
        var step = current();
        if (w.restUntil > 0) {
            choices.add("End rest");
            choices.add("+30 sec");
        } else if (step != null) {
            choices.add("Log set");
            choices.add("Reps");
            if (step[5] != 0) { choices.add("Weight"); }
            choices.add("RIR");
            choices.add("Skip set");
        }
        if (w.hasWork()) { choices.add("Finish"); }
        if (w.cursor > 0) { choices.add("Undo"); }
        choices.add("Discard");
        return choices;
    }

    function change(delta) {
        if (edit == null) {
            var count = options().size();
            action = (action + count + delta) % count;
        } else if (edit.equals("Reps")) {
            value = clamp(value + delta, 1, 999);
        } else if (edit.equals("Weight")) {
            var jump = w.plan[3].equals("lb") ? 250 : 50;
            value = clamp(value + delta * jump, current()[5] == 2 ? -50000 : 0, 500000);
        } else if (edit.equals("RIR")) {
            value = clamp(value + delta, -1, 10);
        } else if (edit.equals("Finish")) {
            value = clamp(value + delta, 0, 10);
        }
    }

    function clamp(n, low, high) { return n < low ? low : (n > high ? high : n); }

    function back() {
        if (edit != null || action != 0) { edit = null; action = 0; return; }
        if (!running) { System.exit(); }
        edit = w.hasWork() ? "Finish" : "Discard";
        value = 0;
    }

    function selectAction() {
        if (w.notice != null) { w.notice = null; return; }
        if (edit != null) {
            if (edit.equals("Discard")) {
                w.stopRecording(false);
                w.clear(false);
                running = false;
            } else if (edit.equals("Finish")) {
                w.rpe = value;
                w.finish();
                running = w.ended == 0;
            } else if (edit.equals("Reps")) { reps = value; }
            else if (edit.equals("Weight")) { weight = value; }
            else if (edit.equals("RIR")) { rir = value; }
            edit = null;
            action = 0;
            return;
        }

        var choices = options();
        var choice = choices[action % choices.size()];
        action = 0;
        if (choice.equals("Exit")) { System.exit(); }
        else if (choice.equals("Sync again")) { w.sync(); }
        else if (choice.equals("Start") || choice.equals("Resume")) {
            w.begin();
            running = true;
            reset();
        } else if (choice.equals("Log set")) {
            w.logSet(reps, weight, rir);
            reset();
        } else if (choice.equals("Skip set")) {
            w.cursor++;
            if (!w.persist()) { w.restore(); }
            reset();
        } else if (choice.equals("Undo")) {
            w.undo();
            reset();
        } else if (choice.equals("End rest")) {
            w.restUntil = 0;
            w.persist();
        } else if (choice.equals("+30 sec")) {
            w.restUntil += 30;
            w.persist();
        } else {
            edit = choice;
            value = choice.equals("Reps") ? reps : choice.equals("Weight") ? weight :
                choice.equals("RIR") ? rir : 0;
        }
    }

    function duration(seconds) {
        seconds = seconds < 0 ? 0 : seconds;
        return (seconds / 60).toString() + ":" + (seconds % 60).format("%02d");
    }

    function loadText(amount) {
        var unit = w.plan[3];
        if (amount % 100 == 0) { return (amount / 100).toString() + " " + unit; }
        return (amount / 100.0).format(amount % 10 == 0 ? "%.1f" : "%.2f") + " " + unit;
    }

    function line(dc, y, text, font, color) {
        var width = dc.getWidth() * (y < 21 || y > 79 ? 64 : 88) / 100;
        if (dc.getTextWidthInPixels(text, font) > width) { font = SMALL; }
        if (dc.getTextWidthInPixels(text, font) > width) {
            while (text.length() > 1 && dc.getTextWidthInPixels(text + "...", font) > width) {
                text = text.substring(0, text.length() - 1);
            }
            text += "...";
        }
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawText(dc.getWidth()/2, dc.getHeight()*y/100, font, text,
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    function heading(dc, title) {
        if (dc.getTextWidthInPixels(title, MEDIUM) <= dc.getWidth()*85/100) {
            line(dc, 35, title, MEDIUM, WHITE);
            return;
        }
        var best = 0;
        for (var i = 1; i < title.length(); i++) {
            if (title.substring(i, i+1).equals(" ") &&
                (i - title.length()/2).abs() < (best - title.length()/2).abs()) { best = i; }
        }
        if (best == 0) { line(dc, 35, title, SMALL, WHITE); return; }
        line(dc, 29, title.substring(0, best), SMALL, WHITE);
        line(dc, 41, title.substring(best, title.length()), SMALL, WHITE);
    }

    function onUpdate(dc) {
        if (w.plan != previousPlan) {
            previousPlan = w.plan;
            running = false;
            reset();
        }
        dc.setColor(WHITE, Graphics.COLOR_BLACK);
        dc.clear();
        var now = Time.now().value();
        if (w.notice != null) {
            line(dc, 36, w.notice, MEDIUM, AMBER);
            line(dc, 62, "Select to close", SMALL, WHITE);
            return;
        }
        if (w.plan == null) {
            line(dc, 21, "BODVOD", MEDIUM, MINT);
            line(dc, 44, w.synced ? "Saved" : "Open a workout", BIG, WHITE);
            line(dc, 58, w.synced ? "In phone history" : "on your iPhone", MEDIUM, WHITE);
            line(dc, 76, "Send to Garmin", SMALL, MINT);
            return;
        }
        if (edit != null) {
            if (edit.equals("Discard")) {
                line(dc, 25, "Discard workout?", MEDIUM, AMBER);
                line(dc, 45, "Watch sets will", MEDIUM, WHITE);
                line(dc, 57, "be lost", MEDIUM, WHITE);
                line(dc, 76, "Select to discard", SMALL, AMBER);
            } else {
                var finish = edit.equals("Finish");
                line(dc, 24, finish ? "Session RPE" : edit, MEDIUM, MINT);
                var label = edit.equals("Weight") ? loadText(value) :
                    (value < 0 || (finish && value == 0)) ? "Unset" : value.toString();
                line(dc, 45, label, BIG, WHITE);
                line(dc, 62, "Up / down to edit", SMALL, WHITE);
                line(dc, 78, finish ? "Save workout" : "Apply", MEDIUM, MINT);
            }
            return;
        }
        var choices = options();
        action = action % choices.size();
        var choice = choices[action];
        if (w.ended > 0) {
            line(dc, 18, w.fitFailed ? "FIT incomplete" : "BODVOD", SMALL, AMBER);
            line(dc, 34, w.rows.size().toString() + " sets", BIG, WHITE);
            line(dc, 52, now < w.retryAt ? "Syncing..." : "Open BodVod", MEDIUM, MINT);
            line(dc, 64, "on your iPhone", SMALL, WHITE);
        } else if (!running) {
            line(dc, 15, "BODVOD", SMALL, MINT);
            heading(dc, w.plan[2]);
            line(dc, 56, w.plan[5].size().toString() + " sets", BIG, WHITE);
            line(dc, 69, w.plan[3], SMALL, WHITE);
        } else {
            var step = current();
            var hr = Activity.getActivityInfo().currentHeartRate;
            var status = duration(now - w.started);
            if (hr != null) { status += "  " + hr.toString() + " bpm"; }
            line(dc, 15, status, SMALL, MINT);
            if (step == null) {
                line(dc, 37, "Sets logged", MEDIUM, WHITE);
                line(dc, 55, w.rows.size().toString(), BIG, MINT);
            } else {
                heading(dc, w.plan[4][step[0]]);
                if (w.restUntil > 0) {
                    line(dc, 56, "Rest " + duration(w.restUntil-now), BIG, AMBER);
                } else {
                    var target = reps.toString() + " reps";
                    if (step[5] != 0) { target = reps.toString() + " x " + loadText(weight); }
                    line(dc, 56, target, BIG, WHITE);
                }
                var detail = (w.cursor+1).toString() + "/" + w.plan[5].size().toString();
                if (step[6] == 1) { detail += " Warm-up"; }
                else if (step[5] == 3) { detail += " each"; }
                if (rir >= 0) { detail += " RIR " + rir.toString(); }
                line(dc, 69, detail, SMALL, WHITE);
            }
        }
        line(dc, 83, "< " + choice + " >", MEDIUM, choice.equals("Discard") ? AMBER : MINT);
    }
}
