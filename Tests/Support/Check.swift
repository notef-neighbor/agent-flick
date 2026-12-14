import Foundation

/// Records a failed expectation with its location and keeps going, so one run reports every broken rule.
struct Check {
    nonisolated(unsafe) static var failures = 0
    nonisolated(unsafe) static var passes = 0
}

func expect(_ condition: @autoclosure () -> Bool, _ message: @autoclosure () -> String = "",
            file: StaticString = #file, line: UInt = #line) {
    if condition() { Check.passes += 1; return }
    Check.failures += 1
    let text = message()
    FileHandle.standardError.write(Data("  FAILED line \(line)\(text.isEmpty ? "" : ": " + text)\n".utf8))
}

func expectEqual<T: Equatable>(_ a: @autoclosure () -> T, _ b: @autoclosure () -> T, _ message: @autoclosure () -> String = "",
                               file: StaticString = #file, line: UInt = #line) {
    let (x, y) = (a(), b())
    expect(x == y, "\(message()) got \(x), want \(y)", file: file, line: line)
}

/// Ends the test executable: non-zero when any expectation failed.
func finish(_ suite: String) -> Never {
    print("\(suite): \(Check.passes) checks, \(Check.failures) failed")
    exit(Check.failures == 0 ? 0 : 1)
}
