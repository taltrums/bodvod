import Foundation

// A minimal assertion harness.
//
// Why this exists: Xcode is not installed on this machine, and the Command Line
// Tools toolchain ships neither XCTest nor swift-testing, so `swift test` cannot
// run at all. Suites are therefore plain functions taking a `TestContext`, which
// makes the eventual move to swift-testing mechanical: `expect` becomes
// `#expect`, and each `TestCase` becomes an `@Test` function.

/// Records assertion results for a single test case.
final class TestContext {
    private(set) var failures: [String] = []
    private(set) var assertionCount = 0

    /// Notes emitted by a case for human inspection under `--verbose`.
    private(set) var notes: [String] = []

    func expect(
        _ condition: Bool,
        _ message: @autoclosure () -> String,
        file: StaticString = #fileID,
        line: UInt = #line
    ) {
        assertionCount += 1
        if !condition {
            failures.append("\(message()) — \(file):\(line)")
        }
    }

    func expectEqual<T: Equatable>(
        _ actual: T,
        _ expected: T,
        _ label: @autoclosure () -> String = "",
        file: StaticString = #fileID,
        line: UInt = #line
    ) {
        assertionCount += 1
        if actual != expected {
            let prefix = label().isEmpty ? "" : "\(label()): "
            failures.append("\(prefix)expected \(expected), got \(actual) — \(file):\(line)")
        }
    }

    /// Floating-point comparison. Training math is full of ratios and decays, so
    /// exact equality is almost never the right check.
    func expectClose(
        _ actual: Double,
        _ expected: Double,
        tolerance: Double = 0.0001,
        _ label: @autoclosure () -> String = "",
        file: StaticString = #fileID,
        line: UInt = #line
    ) {
        assertionCount += 1
        if !actual.isFinite || abs(actual - expected) > tolerance {
            let prefix = label().isEmpty ? "" : "\(label()): "
            failures.append(
                "\(prefix)expected \(expected) ± \(tolerance), got \(actual) — \(file):\(line)"
            )
        }
    }

    func expectGreater<T: Comparable>(
        _ actual: T,
        _ bound: T,
        _ label: @autoclosure () -> String = "",
        file: StaticString = #fileID,
        line: UInt = #line
    ) {
        assertionCount += 1
        if !(actual > bound) {
            let prefix = label().isEmpty ? "" : "\(label()): "
            failures.append("\(prefix)expected > \(bound), got \(actual) — \(file):\(line)")
        }
    }

    func fail(_ message: String, file: StaticString = #fileID, line: UInt = #line) {
        assertionCount += 1
        failures.append("\(message) — \(file):\(line)")
    }

    /// Attach context for a human reader. Shown only with `--verbose`.
    func note(_ text: String) {
        notes.append(text)
    }
}

// Suites are declared as global `let`s, so under Swift 6 strict concurrency they
// must be Sendable. The bodies are `@Sendable` closures; only their *captures* are
// constrained, so handing each one a fresh non-Sendable TestContext stays legal.
struct TestCase: Sendable {
    let name: String
    let body: @Sendable (TestContext) throws -> Void

    init(_ name: String, _ body: @escaping @Sendable (TestContext) throws -> Void) {
        self.name = name
        self.body = body
    }
}

struct TestSuite: Sendable {
    let name: String
    let cases: [TestCase]

    init(_ name: String, _ cases: [TestCase]) {
        self.name = name
        self.cases = cases
    }
}

// MARK: - Runner

struct RunOptions {
    var verbose = false
    /// Substring filter on "Suite/case" names.
    var filter: String?
}

struct RunReport {
    var passed = 0
    var failed = 0
    var assertions = 0
    var failureDetail: [String] = []

    var isSuccess: Bool { failed == 0 }
}

enum Ansi {
    // Only colourise when attached to a terminal; keeps CI and piped logs clean.
    static let enabled = isatty(STDOUT_FILENO) == 1

    static func wrap(_ code: String, _ text: String) -> String {
        enabled ? "\u{1B}[\(code)m\(text)\u{1B}[0m" : text
    }

    static func green(_ t: String) -> String { wrap("32", t) }
    static func red(_ t: String) -> String { wrap("31;1", t) }
    static func yellow(_ t: String) -> String { wrap("33", t) }
    static func dim(_ t: String) -> String { wrap("2", t) }
    static func bold(_ t: String) -> String { wrap("1", t) }
}

func run(suites: [TestSuite], options: RunOptions) -> RunReport {
    var report = RunReport()
    let started = Date()

    for suite in suites {
        let selected = suite.cases.filter { testCase in
            guard let filter = options.filter else { return true }
            return "\(suite.name)/\(testCase.name)".localizedCaseInsensitiveContains(filter)
        }
        guard !selected.isEmpty else { continue }

        print(Ansi.bold(suite.name))

        for testCase in selected {
            let context = TestContext()
            var thrown: Error?
            do {
                try testCase.body(context)
            } catch {
                thrown = error
            }

            report.assertions += context.assertionCount

            if let thrown {
                context.fail("threw \(type(of: thrown)): \(thrown)")
            }

            if context.failures.isEmpty {
                report.passed += 1
                let count = Ansi.dim("(\(context.assertionCount))")
                print("  \(Ansi.green("✓")) \(testCase.name) \(count)")
            } else {
                report.failed += 1
                print("  \(Ansi.red("✗")) \(testCase.name)")
                for failure in context.failures {
                    print("      \(Ansi.red("·")) \(failure)")
                    report.failureDetail.append("\(suite.name)/\(testCase.name): \(failure)")
                }
            }

            if options.verbose, !context.notes.isEmpty {
                for note in context.notes {
                    for line in note.split(separator: "\n", omittingEmptySubsequences: false) {
                        print("      \(Ansi.dim(String(line)))")
                    }
                }
            }
        }
        print("")
    }

    let elapsed = Date().timeIntervalSince(started)
    let summary =
        "\(report.passed) passed, \(report.failed) failed, "
        + "\(report.assertions) assertions in \(String(format: "%.2fs", elapsed))"
    print(report.isSuccess ? Ansi.green(summary) : Ansi.red(summary))

    return report
}
