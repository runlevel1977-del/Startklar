import Foundation

struct ShellResult {
    var status: Int32
    var stdout: Data
    var stderr: Data

    var text: String {
        let out = String(data: stdout, encoding: .utf8) ?? ""
        let err = String(data: stderr, encoding: .utf8) ?? ""
        return (out + "\n" + err).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

enum Shell {
    static func run(_ path: String, _ args: [String], directory: URL? = nil, input: Data? = nil) -> ShellResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = args
        process.currentDirectoryURL = directory
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        if let input {
            let inPipe = Pipe()
            process.standardInput = inPipe
            do {
                try process.run()
            } catch {
                return ShellResult(status: 1, stdout: Data(), stderr: Data(String(describing: error).utf8))
            }
            inPipe.fileHandleForWriting.write(input)
            try? inPipe.fileHandleForWriting.close()
            return finish(process, outPipe, errPipe)
        }
        do {
            try process.run()
        } catch {
            return ShellResult(status: 1, stdout: Data(), stderr: Data(String(describing: error).utf8))
        }
        return finish(process, outPipe, errPipe)
    }

    static func plist(_ path: String, _ args: [String]) -> [String: Any]? {
        let result = run(path, args)
        guard result.status == 0 else { return nil }
        return try? PropertyListSerialization.propertyList(from: result.stdout, options: [], format: nil) as? [String: Any]
    }

    private static func finish(_ process: Process, _ outPipe: Pipe, _ errPipe: Pipe) -> ShellResult {
        let group = DispatchGroup()
        var stdout = Data()
        var stderr = Data()
        group.enter()
        DispatchQueue.global().async {
            stdout = outPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        group.enter()
        DispatchQueue.global().async {
            stderr = errPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        group.wait()
        process.waitUntilExit()
        return ShellResult(status: process.terminationStatus, stdout: stdout, stderr: stderr)
    }
}
