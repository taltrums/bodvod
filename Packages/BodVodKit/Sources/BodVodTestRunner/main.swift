import BodVodCore
import Foundation

// Entry point for the engine test suite.
//
//   swift run BodVodTestRunner                 run everything
//   swift run BodVodTestRunner --verbose       include per-case notes
//   swift run BodVodTestRunner --filter plate  run matching cases only

var options = RunOptions()
var arguments = Array(CommandLine.arguments.dropFirst())

while let argument = arguments.first {
    arguments.removeFirst()
    switch argument {
    case "--verbose", "-v":
        options.verbose = true
    case "--filter", "-f":
        guard let value = arguments.first else {
            FileHandle.standardError.write(Data("--filter needs a value\n".utf8))
            exit(2)
        }
        arguments.removeFirst()
        options.filter = value
    case "--help", "-h":
        print(
            """
            BodVod engine tests

              --verbose, -v        print per-case diagnostic notes
              --filter, -f <text>  only run cases whose Suite/name matches <text>
              --help, -h           this message
            """
        )
        exit(0)
    default:
        FileHandle.standardError.write(Data("unknown argument: \(argument)\n".utf8))
        exit(2)
    }
}

print("BodVod engine — schema v\(BodVod.schemaVersion), \(BodVod.buildSummary)\n")

let report = run(suites: allSuites, options: options)
exit(report.isSuccess ? 0 : 1)
