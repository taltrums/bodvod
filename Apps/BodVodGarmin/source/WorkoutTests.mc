import Toybox.Lang;
import Toybox.Test;
import Toybox.Time;

(:test)
class TestWorkout extends Workout {
    var lastMessage;
    function initialize() { Workout.initialize(); }
    function send(data) { lastMessage = data; }
}

(:test)
function testHandoff(logger as Test.Logger) as Boolean {
    var first = "12345678-1234-1234-1234-123456789012";
    var second = "12345678-1234-1234-1234-123456789013";
    var plan = ["BV1.plan", first, "Push", "kg", ["Bench press"],
        [[0,0,10,2500,45,1,1], [0,1,8,6000,90,1,0], [0,2,8,6000,90,1,0]]];
    var w = new TestWorkout();
    w.clear(false);
    w.receive(plan);
    Test.assert(w.plan != null);
    w.started = Time.now().value();
    w.logSet(10, 2500, -1);
    Test.assert(!w.hasWork() && w.restUntil > 0);
    w.receive(plan);
    Test.assert(w.cursor == 1);
    w.undo();
    Test.assert(w.rows.size() == 0 && w.cursor == 0);
    w.cursor = 1;
    w.logSet(7, 6250, 1);
    Test.assert(w.hasWork());
    w.finish();

    var reopened = new TestWorkout();
    reopened.sync();
    var result = reopened.lastMessage as Array;
    Test.assert(result[0].equals("BV1.done") && result[1].equals(first));
    var logged = result[5] as Array<Array<Number>>;
    Test.assert(logged.size() == 1 && logged[0].size() == 6);
    Test.assert(logged[0][1] == 1 && logged[0][2] == 7 && logged[0][3] == 6250);
    reopened.receive(["BV1.saved", second]);
    Test.assert(reopened.plan != null);
    reopened.receive(["BV1.saved", first]);
    Test.assert(reopened.plan == null && reopened.synced);
    return true;
}
