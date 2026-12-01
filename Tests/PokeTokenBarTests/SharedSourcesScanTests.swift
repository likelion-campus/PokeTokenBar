import XCTest

/// Windows port guard. `Sources/PokeTokenBar/mac-only.txt` lists what Windows does not build; everything else is the
/// "shared set". The shared set may only grow: a shared file must not import an Apple-only framework and may use
/// `#if os(` / `#if canImport(` only in the three import-guard shapes (body-level conditionals live in `Platform/`).
enum SharedSources {
    static let repoRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static let sourcesRoot = repoRoot.appendingPathComponent("Sources/PokeTokenBar")
    static let sourcesList = sourcesRoot.appendingPathComponent("mac-only.txt")
    static let testsRoot = repoRoot.appendingPathComponent("Tests/PokeTokenBarTests")
    static let testsList = testsRoot.appendingPathComponent("mac-only.txt")

    /// Entries of a list file: one path per line, `#` comments, CRLF tolerated. A trailing `/` marks a directory.
    static func macOnly(listURL: URL) throws -> Set<String> {
        let text = try String(contentsOf: listURL, encoding: .utf8)
        return Set(text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") })
    }

    static func isListed(_ relative: String, in entries: Set<String>) -> Bool {
        entries.contains { $0.hasSuffix("/") ? relative.hasPrefix($0) : relative == $0 }
    }

    static func allSwiftFiles(root: URL) -> [URL] {
        guard let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else { return [] }
        return (e.allObjects as! [URL]).filter { $0.pathExtension == "swift" }.sorted { $0.path < $1.path }
    }

    static func relativePath(_ url: URL, root: URL) -> String {
        String(url.standardizedFileURL.path.dropFirst(root.standardizedFileURL.path.count + 1))
    }

    static func sharedFiles(root: URL, listURL: URL) throws -> [URL] {
        let entries = try macOnly(listURL: listURL)
        return allSwiftFiles(root: root).filter { !isListed(relativePath($0, root: root), in: entries) }
    }

    static let appleOnly = SharedSourcesScanTests.appleOnly

    private static let importRegex = try! NSRegularExpression(
        pattern: #"^\s*(?:@\w+(?:\([^)]*\))?\s+)*import\s+(?:(?:struct|class|enum|protocol|func|var|let|typealias)\s+)?([A-Za-z0-9_]+)"#)
    private static let conditionRegex = try! NSRegularExpression(pattern: #"\b(?:os|canImport|arch|targetEnvironment)\("#)

    static func lines(of url: URL) throws -> [String] {
        try String(contentsOf: url, encoding: .utf8).components(separatedBy: .newlines)
    }

    /// Modules imported on one source line, in any form (attributes, `;`-joined statements, trailing comments).
    static func importedModules(in line: String) -> [String] {
        let code = line.components(separatedBy: "//").first ?? line
        return code.components(separatedBy: ";").compactMap { statement in
            guard let m = importRegex.firstMatch(in: statement, range: NSRange(statement.startIndex..., in: statement)),
                  let r = Range(m.range(at: 1), in: statement) else { return nil }
            return String(statement[r])
        }
    }

    /// The one shared file that may import CoreGraphics (guarded by `canImport`); see its header comment.
    static let coreGraphicsShim = "Platform/MacGeometryImport.swift"

    /// The shim may only be the guarded CoreGraphics import (comments aside). Any other import, or a different guard,
    /// puts the file back under the normal import check.
    static func isExactShim(_ url: URL) throws -> Bool {
        let code = try lines(of: url).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("//") }
        return code == ["#if canImport(CoreGraphics)", "import CoreGraphics", "#endif"]
    }

    /// One message per Apple-only import in `files`.
    static func importViolations(in files: [URL], root: URL) throws -> [String] {
        var out: [String] = []
        for url in files {
            if relativePath(url, root: root) == coreGraphicsShim, try isExactShim(url) { continue }
            for line in try lines(of: url) {
                for module in importedModules(in: line) where appleOnly.contains(module) {
                    out.append("\(relativePath(url, root: root)) imports \(module). Add it to mac-only.txt, or route the call through Platform.")
                }
            }
        }
        return out
    }

    /// One message per Apple-only import in test `files` that is not inside a `#if os(macOS)` / `#if canImport(…)` branch (a shared test file may
    /// import AppKit for the Mac and nothing there for Windows). An `#else` branch is not guarded by its `#if`.
    static func testImportViolations(in files: [URL], root: URL) throws -> [String] {
        var out: [String] = []
        for url in files {
            var guarded: [Bool] = []
            for (i, raw) in try lines(of: url).enumerated() {
                let l = raw.trimmingCharacters(in: .whitespaces)
                if l.hasPrefix("#if") { guarded.append(l.hasPrefix("#if os(macOS)") || l.hasPrefix("#if canImport(")) }
                else if l.hasPrefix("#else") || l.hasPrefix("#elseif"), !guarded.isEmpty { guarded[guarded.count - 1] = false }
                else if l.hasPrefix("#endif"), !guarded.isEmpty { guarded.removeLast() }
                else if !guarded.contains(true) {
                    for module in importedModules(in: raw) where appleOnly.contains(module) {
                        out.append("\(relativePath(url, root: root)):\(i + 1) imports \(module) in a test file Windows builds. Add the file to Tests/PokeTokenBarTests/mac-only.txt, or put the import in `#if os(macOS)`.")
                    }
                }
            }
        }
        return out
    }

    /// The only conditionals a shared file may contain: each guard is the opening line followed by these lines.
    static let guardShapes: [[String]] = [
        ["#if canImport(FoundationNetworking)", "import FoundationNetworking", "#endif"],
        ["#if canImport(CryptoKit)", "import CryptoKit", "#else", "import Crypto", "#endif"],
        ["#if canImport(SQLite3)", "import SQLite3", "#else", "import CSQLite", "#endif"],
    ]

    static func guardViolations(in files: [URL], root: URL) throws -> [String] {
        var out: [String] = []
        for url in files {
            let rel = relativePath(url, root: root)
            if rel.hasPrefix("Platform/") { continue }
            let ls = try lines(of: url).map { $0.trimmingCharacters(in: .whitespaces) }
            var covered = Set<Int>()
            for (i, l) in ls.enumerated() where (l.hasPrefix("#if") || l.hasPrefix("#elseif"))
                && conditionRegex.firstMatch(in: l, range: NSRange(l.startIndex..., in: l)) != nil {
                if let shape = guardShapes.first(where: { Array(ls[i...].prefix($0.count)) == $0 }) {
                    covered.formUnion(i..<(i + shape.count))
                } else {
                    out.append("\(rel):\(i + 1) has `\(l)`. Only the three import guards are allowed outside Platform/.")
                }
            }
            for (i, l) in ls.enumerated() where !covered.contains(i)
                && !Set(importedModules(in: l)).isDisjoint(with: ["CryptoKit", "SQLite3"]) {
                out.append("\(rel):\(i + 1) has `\(l)` outside its import guard.")
            }
        }
        return out
    }

    /// Windows XCTest cannot discover a synchronous test method that is main-actor isolated (the run dies with
    /// "0 tests"). `texts` is every test file (rel path, source) so an extension finds its class's isolation;
    /// only `reportable` files (the ones Windows builds) produce messages.
    static func syncMainActorTestViolations(texts: [(rel: String, text: String)], reportable: Set<String>) -> [String] {
        let classRegex = try! NSRegularExpression(pattern: #"^(?:(?:@\w+|private|fileprivate|internal|public|final)\s+)*class\s+(\w+)"#)
        let extRegex = try! NSRegularExpression(pattern: #"^(?:(?:@\w+|private|fileprivate|internal|public)\s+)*extension\s+(\w+)"#)
        let funcRegex = try! NSRegularExpression(pattern: #"\bfunc\s+(test\w*)\s*\(\s*\)"#)
        func name(_ r: NSRegularExpression, _ l: String) -> String? {
            guard let m = r.firstMatch(in: l, range: NSRange(l.startIndex..., in: l)), let g = Range(m.range(at: 1), in: l) else { return nil }
            return String(l[g])
        }
        let split = texts.map { ($0.rel, $0.text.components(separatedBy: .newlines)) }
        var isolated = Set<String>()
        for (_, ls) in split {
            for (i, l) in ls.enumerated() where !l.hasPrefix(" ") {
                guard let n = name(classRegex, l) else { continue }
                if l.contains("@MainActor") || (i > 0 && ls[i - 1].trimmingCharacters(in: .whitespaces) == "@MainActor") { isolated.insert(n) }
            }
        }
        var out: [String] = []
        for (rel, ls) in split where reportable.contains(rel) {
            var ownerIsolated = false
            for (i, l) in ls.enumerated() {
                if !l.hasPrefix(" ") {
                    let prevMain = i > 0 && ls[i - 1].trimmingCharacters(in: .whitespaces) == "@MainActor"
                    if let n = name(classRegex, l) ?? name(extRegex, l) {
                        ownerIsolated = isolated.contains(n) || l.contains("@MainActor") || prevMain
                    } else if l.hasPrefix("}") == false, !l.isEmpty, !l.hasPrefix("@"), !l.hasPrefix("//") { ownerIsolated = false }
                    continue
                }
                guard name(funcRegex, l) != nil, !l.contains("async"), !l.contains("nonisolated") else { continue }
                let trimmedPrev = i > 0 ? ls[i - 1].trimmingCharacters(in: .whitespaces) : ""
                if ownerIsolated || l.contains("@MainActor") || trimmedPrev == "@MainActor" {
                    out.append("\(rel):\(i + 1) `\(l.trimmingCharacters(in: .whitespaces))` is a synchronous test on the main actor. Make it async: Windows XCTest does not discover synchronous tests in a @MainActor class and the whole run reports 0 tests.")
                }
            }
        }
        return out
    }

    /// A `func test…()` that XCTest never runs: one declared outside a class that inherits `XCTestCase` (after the class's closing brace, in a
    /// `private extension` of another type, or free). It compiles, so nothing says it guards nothing. `texts` is every test file (rel path, source):
    /// a class is a test case when its inheritance list names `XCTestCase` or another test case (settled across files), and an `extension` of one
    /// is too. The owner of a member is the last declaration at column 0 above it (`}`, `@attributes`, comments and `#if` lines do not change it),
    /// so a nested helper type inside a test case is still owned by that case. Only zero-argument `test…` functions count: XCTest discovers no others.
    static func testsOutsideATestCase(texts: [(rel: String, text: String)]) -> [String] {
        let classRegex = try! NSRegularExpression(pattern: #"^(?:(?:@\w+|private|fileprivate|internal|public|open|final)\s+)*class\s+(\w+)\s*(?:<[^>]*>)?\s*:\s*([^{]*)"#)
        let extRegex = try! NSRegularExpression(pattern: #"^(?:(?:@\w+|private|fileprivate|internal|public)\s+)*extension\s+(\w+)"#)
        let funcRegex = try! NSRegularExpression(pattern: #"\bfunc\s+test\w*\s*\(\s*\)"#)
        func groups(_ r: NSRegularExpression, _ l: String) -> [String]? {
            guard let m = r.firstMatch(in: l, range: NSRange(l.startIndex..., in: l)) else { return nil }
            return (1..<m.numberOfRanges).map { Range(m.range(at: $0), in: l).map { String(l[$0]) } ?? "" }
        }
        let attributes = try! NSRegularExpression(pattern: #"^(?:@\w+(?:\([^)]*\))?\s*)+"#)
        /// A line that starts a declaration at column 0 (not a closing brace, a comment, an `#if`, or attributes alone on their own line).
        func topLevel(_ l: String) -> Bool {
            guard let c = l.first, c != " ", c != "\t", !"}#/*)]".contains(c) else { return false }
            let bare = attributes.stringByReplacingMatches(in: l, range: NSRange(l.startIndex..., in: l), withTemplate: "")
            return !bare.trimmingCharacters(in: .whitespaces).isEmpty
        }
        let split = texts.map { ($0.rel, $0.text.components(separatedBy: .newlines)) }
        var supers: [String: [String]] = [:]
        for (_, ls) in split {
            for l in ls where topLevel(l) {
                if let g = groups(classRegex, l) { supers[g[0]] = g[1].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } }
            }
        }
        var cases: Set<String> = []
        var grew = true
        while grew {
            grew = false
            for (name, list) in supers where !cases.contains(name) && list.contains(where: { $0 == "XCTestCase" || cases.contains($0) }) {
                cases.insert(name)
                grew = true
            }
        }
        var out: [String] = []
        for (rel, ls) in split {
            var owner: String?
            for (i, l) in ls.enumerated() {
                if topLevel(l) {
                    owner = (groups(classRegex, l)?.first) ?? (groups(extRegex, l)?.first)
                }
                guard groups(funcRegex, l) != nil, !l.trimmingCharacters(in: .whitespaces).hasPrefix("//") else { continue }
                if owner.map({ cases.contains($0) }) != true {
                    out.append("\(rel):\(i + 1) `\(l.trimmingCharacters(in: .whitespaces))` is declared outside a class that inherits XCTestCase (owner: \(owner ?? "none")): it compiles and never runs. Move it into the test case.")
                }
            }
        }
        return out
    }

    /// An assertion that compares rectangles with `CGRect.contains(CGRect)` or `intersects`, which swift-corelibs answers differently from CoreGraphics for
    /// frames that touch or have fractional sizes (see the defect log, #390). Shared tests use `PlazaTestGeometry.inside` and `overlaps`. Only the one-line
    /// `XCTAssert…(…)` form is read; a point argument (`CGPoint(…)`) and a range's `contains` are not rectangles. It flags a rectangle argument
    /// (`CGRect(`, a name ending in frame, box, bounds or rect) and a constructed receiver (`CGRect(…).contains(`, `….insetBy(…).contains(`). A
    /// receiver that is a plain variable with an unnamed argument (`frame.contains(r)`) is not seen: use `PlazaTestGeometry` for every rectangle.
    static func rectangleComparisonViolations(texts: [(rel: String, text: String)]) -> [String] {
        let rx = try! NSRegularExpression(pattern: #"XCTAssert\w*\(.*(?:\.intersects\(|(?:CGRect\(|\.insetBy\().*?\)\s*\.contains\((?!\s*CGPoint)|\.contains\(\s*(?:CGRect\(|[\w.\[\]!?]*(?:[fF]rame|[bB]ox|[bB]ounds|[rR]ect)\b\s*[,)]))"#)
        var out: [String] = []
        for (rel, text) in texts {
            for (i, l) in text.components(separatedBy: .newlines).enumerated()
            where rx.firstMatch(in: l, range: NSRange(l.startIndex..., in: l)) != nil {
                out.append("\(rel):\(i + 1) `\(l.trimmingCharacters(in: .whitespaces))` compares rectangles with CGRect.contains/intersects, which differ on Windows. Use PlazaTestGeometry.inside / overlaps.")
            }
        }
        return out
    }

    /// The shared node storage marked `@exclusivity(unchecked)` (Team/Plaza/Draw/PlazaNode.swift) must stay plain: no
    /// observers or accessors on the declaration, never passed `inout`, no `_modify` in the file (comments aside).
    /// Returns the unchecked names found and one message per violation.
    static func uncheckedStorageViolations(in text: String, file: String) -> (names: [String], violations: [String]) {
        let ls = text.components(separatedBy: .newlines)
        let decl = try! NSRegularExpression(pattern: #"@exclusivity\(unchecked\).*\bvar\s+(\w+)"#)
        var names: [String] = [], out: [String] = []
        for (i, l) in ls.enumerated() where l.contains("@exclusivity(unchecked)") {
            guard let m = decl.firstMatch(in: l, range: NSRange(l.startIndex..., in: l)), let r = Range(m.range(at: 1), in: l) else {
                out.append("\(file):\(i + 1) @exclusivity(unchecked) is not on a var")
                continue
            }
            let name = String(l[r])
            names.append(name)
            let next = ls[(i + 1)...].first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }?.trimmingCharacters(in: .whitespaces) ?? ""
            if l.contains("{") || ["{", "didSet", "willSet", "_modify"].contains(where: { next.hasPrefix($0) }) {
                out.append("\(file):\(i + 1) `\(name)` has observers or accessors")
            }
        }
        for (i, l) in ls.enumerated() {
            let code = l.components(separatedBy: "//").first ?? l
            if code.contains("_modify") { out.append("\(file):\(i + 1) has `_modify`") }
            for name in names where code.contains("&\(name)") || code.contains("&self.\(name)") {
                out.append("\(file):\(i + 1) passes `\(name)` inout")
            }
        }
        return (names, out)
    }

    static func lineCount(of files: [URL]) throws -> Int {
        try files.reduce(0) { $0 + (try String(contentsOf: $1, encoding: .utf8).split(whereSeparator: \.isNewline).count) }
    }
}

final class SharedSourcesScanTests: XCTestCase {
    static let appleOnly: Set<String> = ["AppKit", "SwiftUI", "SpriteKit", "CoreGraphics", "CoreText", "QuartzCore", "ImageIO",
                                          "UniformTypeIdentifiers", "Network", "Security", "LocalAuthentication", "ServiceManagement",
                                          "UserNotifications", "Darwin", "Metal", "Combine",
                                          "WebKit", "IOKit", "CoreServices", "ApplicationServices", "CoreImage", "AVFoundation",
                                          "OSLog", "os", "Cocoa", "Carbon"]  // not CoreFoundation: Foundation re-exports it on Windows too

    func testEveryListedPathExists() throws {
        for (list, root) in [(SharedSources.sourcesList, SharedSources.sourcesRoot), (SharedSources.testsList, SharedSources.testsRoot)] {
            for entry in try SharedSources.macOnly(listURL: list) {
                var isDir: ObjCBool = false
                let exists = FileManager.default.fileExists(atPath: root.appendingPathComponent(entry).path, isDirectory: &isDir)
                XCTAssertTrue(exists, "\(list.lastPathComponent) lists \(entry), which does not exist")
                if entry.hasSuffix("/") { XCTAssertTrue(isDir.boolValue, "\(entry) ends with / but is not a directory") }
                else { XCTAssertFalse(isDir.boolValue, "\(list.lastPathComponent) lists directory \(entry) without a trailing /") }
            }
        }
    }

    func testSharedFilesImportNothingAppleOnly() throws {
        let files = try SharedSources.sharedFiles(root: SharedSources.sourcesRoot, listURL: SharedSources.sourcesList)
        XCTAssertFalse(files.isEmpty)
        let bad = try SharedSources.importViolations(in: files, root: SharedSources.sourcesRoot)
        XCTAssertEqual(bad, [])
    }

    /// The same mistake in a test file the Windows test target builds broke that whole target while the Mac built (`import CoreGraphics` in a helper).
    func testSharedTestFilesImportNothingAppleOnly() throws {
        let files = try SharedSources.sharedFiles(root: SharedSources.testsRoot, listURL: SharedSources.testsList)
        XCTAssertFalse(files.isEmpty)
        XCTAssertEqual(try SharedSources.testImportViolations(in: files, root: SharedSources.testsRoot), [])
    }

    func testTheTestImportScanCatchesAnInjectedImport() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ptb-testscan-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("Helper.swift")
        try "import XCTest\nimport CoreGraphics\n".write(to: file, atomically: true, encoding: .utf8)
        XCTAssertEqual(try SharedSources.testImportViolations(in: [file], root: dir).count, 1)
        try "import XCTest\n#if os(macOS)\nimport AppKit\n#endif\n".write(to: file, atomically: true, encoding: .utf8)
        XCTAssertEqual(try SharedSources.testImportViolations(in: [file], root: dir), [], "a Mac-only branch is allowed")
        try "import XCTest\n#if os(macOS)\n#else\nimport AppKit\n#endif\n".write(to: file, atomically: true, encoding: .utf8)
        XCTAssertEqual(try SharedSources.testImportViolations(in: [file], root: dir).count, 1, "the else branch is not guarded")
    }

    private func outside(_ files: [(String, String)]) -> [String] {
        SharedSources.testsOutsideATestCase(texts: files.map { (rel: $0.0, text: $0.1) })
    }

    func testEveryTestFunctionIsInsideATestCase() throws {
        let all = SharedSources.allSwiftFiles(root: SharedSources.testsRoot)
        let texts = try all.map { (rel: SharedSources.relativePath($0, root: SharedSources.testsRoot), text: try String(contentsOf: $0, encoding: .utf8)) }
        XCTAssertGreaterThan(texts.count, 100)
        XCTAssertEqual(SharedSources.testsOutsideATestCase(texts: texts), [])
    }

    func testTheScanCatchesATestAfterTheClassAndInAnotherTypesExtension() {
        let after = "final class A: XCTestCase {\n    func testIn() {\n    }\n}\n\nprivate extension Other {\n    func testOut() {\n    }\n}\n"
        XCTAssertEqual(outside([("A.swift", after)]).count, 1)
        XCTAssertTrue(outside([("A.swift", after)])[0].hasPrefix("A.swift:7 "))
        XCTAssertEqual(outside([("A.swift", "final class A: XCTestCase {\n}\nfunc testFree() {\n}\n")]).count, 1)
        // a test case's closing brace, then a struct with a test-looking member: the struct is the owner
        XCTAssertEqual(outside([("A.swift", "@MainActor final class A: XCTestCase {\n}\nstruct S {\n    func testNot() async {\n    }\n}\n")]).count, 1)
    }

    func testTheScanAcceptsWhatXCTestRuns() {
        // a class, its extension (here and in another file), a subclass of a test case, a nested helper, a function with arguments, and a comment
        XCTAssertEqual(outside([("A.swift", "@MainActor\nfinal class A: XCTestCase {\n    func testX() async {\n    }\n    struct H {\n        func testY() {\n        }\n    }\n}\nextension A {\n    func testZ() {\n    }\n}\n"),
                                ("B.swift", "private extension A {\n    func testW() {\n    }\n}\nclass Base: XCTestCase {\n}\nfinal class C: Base {\n    func testV() {\n    }\n}\n"),
                                ("C.swift", "final class D: XCTestCase {\n    func testWithArgument(_ x: Int) {\n    }\n    // func testCommented() {\n}\n#if os(Windows)\n#endif\n")]), [])
    }

    private func rects(_ line: String) -> [String] {
        SharedSources.rectangleComparisonViolations(texts: [(rel: "A.swift", text: line)])
    }

    func testSharedTestsCompareRectanglesWithPlazaTestGeometry() throws {
        let tests = try SharedSources.macOnly(listURL: SharedSources.testsList)
        let texts = try SharedSources.allSwiftFiles(root: SharedSources.testsRoot)
            .map { (rel: SharedSources.relativePath($0, root: SharedSources.testsRoot), url: $0) }
            .filter { !SharedSources.isListed($0.rel, in: tests) }
            .map { (rel: $0.rel, text: try String(contentsOf: $0.url, encoding: .utf8)) }
        XCTAssertGreaterThan(texts.count, 100)
        XCTAssertEqual(SharedSources.rectangleComparisonViolations(texts: texts), [])
    }

    func testTheRectangleScanCatchesContainsAndIntersects() {
        XCTAssertEqual(rects("XCTAssertTrue(window.contains(item.frame), \"x\")").count, 1)
        XCTAssertEqual(rects("XCTAssertTrue(CGRect(origin: .zero, size: s).contains(CGRect(x: 0, y: 0, width: 1, height: 1)))").count, 1)
        XCTAssertEqual(rects("XCTAssertFalse(a.intersects(b))").count, 1)
        XCTAssertEqual(rects("for r in rs { XCTAssertFalse(r.intersects(hole.insetBy(dx: 1, dy: 1)), \"x\") }").count, 1)
        XCTAssertEqual(rects("XCTAssertTrue(plate.contains(seat.box), \"x\")").count, 1)
        XCTAssertEqual(rects("XCTAssertTrue(CGRect(origin: .zero, size: viewport).contains(mine), \"x\")").count, 1, "a constructed receiver")
        XCTAssertEqual(rects("XCTAssertTrue(plate.frame.insetBy(dx: -0.01, dy: -0.01).contains(a.frame), \"x\")").count, 1, "an inset receiver")
        XCTAssertEqual(rects("XCTAssertTrue(CGRect(origin: .zero, size: s).insetBy(dx: -1, dy: -1).contains(r), \"x\")").count, 1)
    }

    func testTheRectangleScanLeavesPointsRangesAndStringsAlone() {
        XCTAssertEqual(rects("XCTAssertTrue(lower.contains(CGPoint(x: t.frame.midX, y: t.frame.midY)))"), [])
        XCTAssertEqual(rects("XCTAssertTrue((7...8).contains(frames))"), [])
        XCTAssertEqual(rects("XCTAssertTrue(CGRect(x: 0, y: 0, width: 4, height: 4).contains(CGPoint(x: 1, y: 1)))"), [], "a point in a constructed rect")
        XCTAssertEqual(rects("XCTAssertTrue(r.insetBy(dx: 1, dy: 1).contains(CGPoint(x: 1, y: 1)))"), [])
        XCTAssertEqual(rects("XCTAssertTrue(calls.contains(\"fill (0.0, 0.0)\"))"), [])
        XCTAssertEqual(rects("XCTAssertTrue(PlazaTestGeometry.inside(item.frame, window))"), [])
        XCTAssertEqual(rects("if window.contains(item.frame) { }"), [])
    }

    func testOnlyTheThreeImportGuardsAppearOutsidePlatform() throws {
        let files = try SharedSources.sharedFiles(root: SharedSources.sourcesRoot, listURL: SharedSources.sourcesList)
        XCTAssertFalse(files.isEmpty)
        let bad = try SharedSources.guardViolations(in: files, root: SharedSources.sourcesRoot)
        XCTAssertEqual(bad, [])
    }

    /// Runs both scanners over a temp dir holding one file with `content`.
    private func scan(_ content: String) throws -> (imports: [String], guards: [String]) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ptb-scan-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("Injected.swift")
        try content.write(to: file, atomically: true, encoding: .utf8)
        return (try SharedSources.importViolations(in: [file], root: dir), try SharedSources.guardViolations(in: [file], root: dir))
    }

    func testTheScanCatchesAnInjectedImport() throws {
        let r = try scan("import Foundation\nimport AppKit\n")
        XCTAssertEqual(r.imports, ["Injected.swift imports AppKit. Add it to mac-only.txt, or route the call through Platform."])
        XCTAssertEqual(r.guards, [])
    }

    func testTheScanCatchesImportVariants() throws {
        for line in ["@_spi(X) import AppKit", "@preconcurrency import SwiftUI", "import Foundation; import AppKit",
                     "import AppKit // why", "import struct AppKit.NSColor", "import os", "import WebKit"] {
            XCTAssertEqual(try scan(line + "\n").imports.count, 1, line)
        }
        XCTAssertEqual(try scan("import Foundation\n// import AppKit\n").imports, [])
    }

    func testTheScanCatchesConditionalsOutsideTheThreeGuards() throws {
        for cond in ["#if os(macOS)", "#if !os(Windows)", "#if !canImport(AppKit)", "#if os(macOS) || os(iOS)",
                     "#if arch(arm64)", "#if targetEnvironment(simulator)", "#if DEBUG && os(macOS)", "#if canImport(AppKit)"] {
            XCTAssertEqual(try scan("\(cond)\nlet x = 1\n#endif\n").guards.count, 1, cond)
        }
        XCTAssertEqual(try scan("#if DEBUG\nlet x = 1\n#elseif os(macOS)\nlet y = 1\n#endif\n").guards.count, 1)
        XCTAssertEqual(try scan("#if canImport(CryptoKit)\nimport CryptoKit\n#else\nimport Crypto\n#endif\n").guards, [])
    }

    func testCryptoKitAndSQLite3NeedTheirGuardInAnyImportForm() throws {
        for line in ["import CryptoKit", "@preconcurrency import CryptoKit", "import SQLite3 // x", "import Foundation; import CryptoKit"] {
            XCTAssertEqual(try scan(line + "\n").guards.count, 1, line)
        }
    }

    func testNoSynchronousMainActorTestRunsOnWindows() throws {
        let tests = try SharedSources.macOnly(listURL: SharedSources.testsList)
        let all = SharedSources.allSwiftFiles(root: SharedSources.testsRoot)
        let texts = try all.map { (rel: SharedSources.relativePath($0, root: SharedSources.testsRoot), text: try String(contentsOf: $0, encoding: .utf8)) }
        let reportable = Set(texts.map(\.rel).filter { !SharedSources.isListed($0, in: tests) })
        XCTAssertEqual(SharedSources.syncMainActorTestViolations(texts: texts, reportable: reportable), [])
    }

    private func syncViolations(_ files: [(String, String)], reportable: [String]? = nil) -> [String] {
        SharedSources.syncMainActorTestViolations(texts: files.map { (rel: $0.0, text: $0.1) }, reportable: Set(reportable ?? files.map(\.0)))
    }

    func testTheScanCatchesSynchronousTestsOnTheMainActor() {
        XCTAssertEqual(syncViolations([("A.swift", "@MainActor\nfinal class A: XCTestCase {\n    func testX() {\n    }\n}\n")]).count, 1)
        XCTAssertEqual(syncViolations([("A.swift", "@MainActor final class A: XCTestCase {\n    func testX() throws {\n    }\n}\n")]).count, 1)
        XCTAssertEqual(syncViolations([("A.swift", "final class A: XCTestCase {\n    @MainActor\n    func testX() {\n    }\n}\n")]).count, 1)
        XCTAssertEqual(syncViolations([("A.swift", "final class A: XCTestCase {\n    @MainActor func testX() {\n    }\n}\n")]).count, 1)
        // an extension in another file inherits the class's isolation; an @MainActor extension isolates its members
        XCTAssertEqual(syncViolations([("A.swift", "@MainActor\nfinal class A: XCTestCase {\n}\n"),
                                       ("B.swift", "extension A {\n    func testX() {\n    }\n}\n")]).count, 1)
        XCTAssertEqual(syncViolations([("A.swift", "final class A: XCTestCase {\n}\n"),
                                       ("B.swift", "@MainActor\nextension A {\n    func testX() {\n    }\n}\n")]).count, 1)
    }

    func testTheScanAcceptsWhatWindowsCanRun() {
        XCTAssertEqual(syncViolations([("A.swift", "@MainActor\nfinal class A: XCTestCase {\n    func testX() async {\n    }\n    func testY() async throws {\n    }\n    nonisolated func testZ() {\n    }\n    func helper() {\n    }\n}\n")]), [])
        XCTAssertEqual(syncViolations([("A.swift", "final class A: XCTestCase {\n    func testX() {\n    }\n}\n")]), [])
        // a file Windows does not build is not reported
        XCTAssertEqual(syncViolations([("A.swift", "@MainActor\nfinal class A: XCTestCase {\n    func testX() {\n    }\n}\n")], reportable: []), [])
        // isolation does not leak into the next, unisolated class
        XCTAssertEqual(syncViolations([("A.swift", "@MainActor\nfinal class A: XCTestCase {\n}\nfinal class B: XCTestCase {\n    func testX() {\n    }\n}\n")]), [])
    }

    func testTheCoreGraphicsShimMustStayExactlyTheGuardedImport() throws {
        func scanShim(_ body: String) throws -> [String] {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ptb-shim-\(UUID().uuidString)")
            let platform = dir.appendingPathComponent("Platform")
            try FileManager.default.createDirectory(at: platform, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: dir) }
            let file = platform.appendingPathComponent("MacGeometryImport.swift")
            try body.write(to: file, atomically: true, encoding: .utf8)
            return try SharedSources.importViolations(in: [file], root: dir)
        }
        XCTAssertEqual(try scanShim("#if canImport(CoreGraphics)\n// why\nimport CoreGraphics\n#endif\n"), [])
        XCTAssertEqual(try scanShim("#if canImport(CoreGraphics)\nimport CoreGraphics\nimport AppKit\n#endif\n").count, 2)
        XCTAssertEqual(try scanShim("import CoreGraphics\n").count, 1)
        XCTAssertEqual(try scanShim("#if canImport(CoreGraphics)\nimport CoreGraphics\n#endif\nimport SwiftUI\n").count, 2)
    }

    func testUncheckedNodeStorageStaysPlain() throws {
        let rel = "Team/Plaza/Draw/PlazaNode.swift"
        let text = try String(contentsOf: SharedSources.sourcesRoot.appendingPathComponent(rel), encoding: .utf8)
        let r = SharedSources.uncheckedStorageViolations(in: text, file: rel)
        XCTAssertEqual(r.violations, [])
        XCTAssertEqual(r.names.count, 17, "the node storage marked unchecked: \(r.names)")
    }

    func testTheUncheckedStorageScanCatchesEachKind() {
        let head = "@exclusivity(unchecked) private var _x = 0\n"
        func count(_ text: String) -> Int { SharedSources.uncheckedStorageViolations(in: text, file: "T.swift").violations.count }
        XCTAssertEqual(count("@exclusivity(unchecked) private var _x = 0 { didSet {} }\n"), 1, "observer on the declaration line")
        XCTAssertEqual(count(head + "    {\n        didSet {}\n    }\n"), 1, "observer block on the next line")
        XCTAssertEqual(count(head + "    willSet { }\n"), 1, "willSet on the next line")
        XCTAssertEqual(count(head + "func f() { g(&_x) }\n"), 1, "passed inout")
        XCTAssertEqual(count(head + "var y: Int { _modify { yield &y } }\n"), 1, "a _modify accessor")
        XCTAssertEqual(count(head + "// _modify in a comment, &_x too\nvar y: Int { get { _x } set { _x = newValue } }\n"), 0, "plain accessors pass")
        XCTAssertEqual(count("@exclusivity(unchecked) func f() {}\n"), 1, "not on a var")
    }

    func testSharedSetDoesNotShrink() throws {
        let floorText = try String(contentsOf: SharedSources.testsRoot.appendingPathComponent("shared-floor.txt"), encoding: .utf8)
        let floor = try XCTUnwrap(Int(floorText.trimmingCharacters(in: .whitespacesAndNewlines)))
        let files = try SharedSources.sharedFiles(root: SharedSources.sourcesRoot, listURL: SharedSources.sourcesList)
        let count = try SharedSources.lineCount(of: files)
        XCTAssertGreaterThanOrEqual(count, floor, "shared set shrank from \(floor) to \(count) lines; moving files into mac-only.txt needs a reason")
    }
}
