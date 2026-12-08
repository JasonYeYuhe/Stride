import XCTest

/// RELEASE-1.5.0.md X4, the contrast list: white text on the system green reads 2.22:1 in light
/// (#34C759) and 2.0:1 in dark (#30D158). Every button or pill that puts white text on the app's
/// green fills it with `Color.filledGreen` (#23863C, 4.62:1), as the paywall's CTA has since 1.4.2.
/// These scans keep a new one from coming back on the system green.
final class ContrastSourceScanTests: XCTestCase {
    private static let sourceRoots = ["Stride/Sources", "StrideMac/Sources", "StrideWidget/Sources"]

    func testTheFilledGreenReadsUnderWhiteText() {
        XCTAssertGreaterThanOrEqual(ColorContrast.ratio(.white, StatsInsights.proChipFill), ColorContrast.textMinimum)
    }

    /// `.borderedProminent` draws its label white on the tint: the tint is never the system green,
    /// and never left to the AccentColor (#34C759).
    func testNoProminentButtonIsTintedTheSystemGreen() throws {
        var offenders: [String] = []
        for (file, lines) in try Self.sources() {
            for (index, line) in lines.enumerated() where line.contains(".buttonStyle(.borderedProminent)") {
                let next = lines[(index + 1)...].first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? ""
                let tint = next.trimmingCharacters(in: .whitespaces)
                // `Color.textGreen` is text's green: the system green again in dark mode (1.5.1 Q4).
                if !tint.hasPrefix(".tint(") || tint.hasPrefix(".tint(.green)") || tint.hasPrefix(".tint(Color.green)")
                    || tint.hasPrefix(".tint(Color.textGreen)") {
                    offenders.append("\(file):\(index + 1)  next line: \(tint)")
                }
            }
        }
        XCTAssertEqual(offenders, [], "fill these with `.tint(Color.filledGreen)` (or another tint white reads on)")
    }

    /// A shape filled with the system green behind content: the selected day, "Add First Habit",
    /// "Unlock with Pro". Strokes, tints at an opacity and the onboarding page dots are not text
    /// backgrounds and are not matched.
    func testNoTextBackgroundIsFilledWithTheSystemGreen() throws {
        let patterns = [".fill(.green)", ".fill(Color.green)", "? Color.green : Color.clear)",
                        ".background(.green)", ".background(Color.green)"]
        var offenders: [String] = []
        for (file, lines) in try Self.sources() {
            for (index, line) in lines.enumerated() where patterns.contains(where: line.contains) {
                offenders.append("\(file):\(index + 1)  \(line.trimmingCharacters(in: .whitespaces))")
            }
        }
        XCTAssertEqual(offenders, [], "use `Color.filledGreen` under white text")
    }

    // MARK: - Sources

    private static var repositoryRoot: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    }

    /// Every Swift file under the roots, as lines. iCloud's "Name 2.swift" copies are not sources.
    private static func sources() throws -> [(String, [String])] {
        var result: [(String, [String])] = []
        let fm = FileManager.default
        for root in sourceRoots {
            let dir = repositoryRoot.appendingPathComponent(root)
            guard fm.fileExists(atPath: dir.path) else { continue }
            let enumerator = try XCTUnwrap(fm.enumerator(at: dir, includingPropertiesForKeys: nil), "\(root) is not readable")
            for case let url as URL in enumerator where url.pathExtension == "swift" {
                if url.deletingPathExtension().lastPathComponent.range(of: #" \d+$"#, options: .regularExpression) != nil { continue }
                let text = try String(contentsOf: url, encoding: .utf8)
                let name = "\(root)/\(url.path.replacingOccurrences(of: dir.path + "/", with: ""))"
                result.append((name, text.components(separatedBy: "\n")))
            }
        }
        return result
    }
}
