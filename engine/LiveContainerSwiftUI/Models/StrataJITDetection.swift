import Foundation

/// Works out from a game's own program whether it needs JIT, so nobody has to know or switch it on.
/// Files like ROMs don't decide it: a native game can have one too.
enum StrataJITDetection {
    /// The game's main program and the libraries it brings, but not its data, which can be tens of gigabytes.
    static func programs(in app: URL, executable: String?) -> [URL] {
        var list = executable.map { [app.appendingPathComponent($0)] } ?? []
        let frameworks = app.appendingPathComponent("Frameworks")
        for item in (try? FileManager.default.contentsOfDirectory(at: frameworks, includingPropertiesForKeys: nil)) ?? [] {
            if item.pathExtension == "dylib" { list.append(item) }
            if item.pathExtension == "framework" { list.append(item.appendingPathComponent(item.deletingPathExtension().lastPathComponent)) }
        }
        return list
    }

    static func scan(_ app: URL, executable: String?) -> (needsJIT: Bool, universal: Bool) {
        let found = programs(in: app, executable: executable).reduce(Int32(0)) { $0 | StrataScanJITFile($1.path) }
        return (found != 0, found & Int32(StrataJITProtocolUniversal) != 0)
    }
}
