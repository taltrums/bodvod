import BodVodCore
import Foundation

// The harness is the thing every other suite's credibility rests on, so it gets
// tested too — by driving a throwaway TestContext and inspecting what it recorded.
let harnessSuite = TestSuite(
    "Harness",
    [
        TestCase("records failures instead of swallowing them") { t in
            let probe = TestContext()
            probe.expect(false, "deliberate failure")
            t.expectEqual(probe.failures.count, 1, "failure count")
            t.expect(
                probe.failures[0].contains("deliberate failure"),
                "failure text should be preserved, got \(probe.failures)"
            )
        },

        TestCase("passing assertions record no failures") { t in
            let probe = TestContext()
            probe.expect(true, "should not appear")
            probe.expectEqual(2 + 2, 4)
            probe.expectClose(0.1 + 0.2, 0.3)
            probe.expectGreater(5, 1)
            t.expect(probe.failures.isEmpty, "unexpected failures: \(probe.failures)")
            t.expectEqual(probe.assertionCount, 4, "assertion count")
        },

        // NaN compares false against everything, so a naive `abs(a-b) > tol`
        // check would silently treat NaN as a pass. It must fail loudly instead:
        // a NaN e1RM or fatigue value is exactly the kind of bug worth catching.
        TestCase("expectClose rejects NaN and infinity") { t in
            let probe = TestContext()
            probe.expectClose(Double.nan, 1.0)
            probe.expectClose(Double.infinity, 1.0)
            t.expectEqual(probe.failures.count, 2, "non-finite values must fail")
        },

        TestCase("thrown errors are reported, not fatal") { t in
            struct Boom: Error {}
            let probe = TestContext()
            do {
                throw Boom()
            } catch {
                probe.fail("threw \(type(of: error)): \(error)")
            }
            t.expectEqual(probe.failures.count, 1, "throw should be recorded")
            t.expect(probe.failures[0].contains("Boom"), "error type should be named")
        },

        TestCase("core module is linked and reports a schema version") { t in
            t.expectGreater(BodVod.schemaVersion, 0, "schema version")
            t.expect(!BodVod.buildSummary.isEmpty, "build summary should be populated")
            t.note("build summary: \(BodVod.buildSummary)")
        },
    ]
)
