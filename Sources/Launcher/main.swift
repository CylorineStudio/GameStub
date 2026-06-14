//
//  main.swift
//  GameStub
//
//  Created by AnemoFlower on 2026/3/6.
//

import Foundation
import AppKit
import MessageProtocol

func log(_ message: String, error: Bool = false) {
    fputs("[GameStub Launcher] \(message)\n", error ? stderr : stdout)
    fflush(error ? stderr : stdout)
}

func cleanup(_ socketPath: String, _ sockfd: Int32) {
    close(sockfd)
    unlink(socketPath)
}

func makeServerSocket() -> (String, Int32) {
    let dateFormatter: DateFormatter = .init()
    dateFormatter.dateFormat = "yyyy_MM_dd-HH-mm-ss"
    let socketPath = "/tmp/gamestub-\(dateFormatter.string(from: .now)).sock"
    unlink(socketPath)
    
    let sockfd = socket(AF_UNIX, SOCK_STREAM, 0)
    if sockfd < 0 {
        perror("socket")
        log("Unable to relay logs and detect process termination, exiting", error: true)
        exit(1)
    }
    
    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    strcpy(&addr.sun_path.0, socketPath)
    let bindResult: Int32 = withUnsafePointer(to: &addr) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            bind(sockfd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
        }
    }
    if bindResult != 0 {
        perror("socket")
        log("Unable to relay logs and detect process termination, exiting", error: true)
        cleanup(socketPath, sockfd)
        exit(1)
    }
    
    return (socketPath, sockfd)
}

func acceptWithTimeout(serverSocket: Int32, timeoutMilliseconds: Int32) -> Int32? {
    var pfd = pollfd()
    pfd.fd = serverSocket
    pfd.events = Int16(POLLIN)
    pfd.revents = 0
    
    let rc = poll(&pfd, 1, timeoutMilliseconds)
    if rc == 0 {
        return nil // timeout
    }
    if rc < 0 {
        perror("poll")
        return nil
    }
    
    let clientSocket: Int32 = accept(serverSocket, nil, nil)
    if clientSocket < 0 {
        perror("accept")
        return nil
    }
    return clientSocket
}

func startSocket() -> Int32 {
    guard let clientSocket: Int32 = acceptWithTimeout(serverSocket: serverSocket, timeoutMilliseconds: 10_000) else {
        log("UDS accept timed out after 10s", error: true)
        log("Unable to relay logs and detect process termination, exiting", error: true)
        exit(0)
    }
    log("UDS connection accepted")
    
    var reader = SocketReader(fd: clientSocket)
    
    while true {
        let message: Message
        do {
            message = try .decode(from: &reader)
        } catch {
            log("Message decode failed: \(error.localizedDescription)", error: true)
            return 1
        }
        
        switch message {
        case .stdout(let content):
            _ = content.withUnsafeBytes { fwrite($0.baseAddress, 1, $0.count, stdout) }
            fflush(stdout)
        case .stderr(let content):
            _ = content.withUnsafeBytes { fwrite($0.baseAddress, 1, $0.count, stderr) }
            fflush(stderr)
        case .exit(let code):
            log("Game exited with exit code \(code)")
            return code
        default:
            log("Unexpected message: \(message)", error: true)
        }
    }
}

let arguments = ProcessInfo.processInfo.arguments

let executableURL = Bundle.main.executableURL ?? URL(fileURLWithPath: arguments[0])
var appBundleURL = executableURL
guard FileManager.default.fileExists(atPath: appBundleURL.path) else {
    log("Executable does not exist: \(executableURL)", error: true)
    exit(EXIT_FAILURE)
}
while true {
    if appBundleURL.pathComponents.count <= 1 {
        log("App bundle not found (failed to locate a .app bundle in parent directories)", error: true)
        exit(EXIT_FAILURE)
    }
    appBundleURL = appBundleURL.deletingLastPathComponent()
    if appBundleURL.pathExtension == "app" {
        break
    }
}

let (socketPath, serverSocket) = makeServerSocket()

log("Listening for UDS connections: \(socketPath)")
listen(serverSocket, 1)

var runnerArguments = [
    "--holder",
    "--working-directory", FileManager.default.currentDirectoryPath,
    "--socket-path", socketPath,
    "--args"
] + arguments.dropFirst()

#if DEBUG_PROCESS_LAUNCH

let process = Process()
process.executableURL = appBundleURL.appending(path: "Contents/MacOS/runner")
process.arguments = runnerArguments
process.currentDirectoryURL = .init(filePath: FileManager.default.currentDirectoryPath)
try process.run()

#else

let configuration: NSWorkspace.OpenConfiguration = .init()
configuration.createsNewApplicationInstance = true
configuration.activates = false
configuration.arguments = runnerArguments

var termSource: DispatchSourceSignal?
var intSource: DispatchSourceSignal?

NSWorkspace.shared.openApplication(at: appBundleURL, configuration: configuration) { application, error in
    if let error {
        log("Failed to launch application: \(error.localizedDescription)", error: true)
        exit(EXIT_FAILURE)
    }
    if let application {
        let pid: Int32 = application.processIdentifier
        log("Application launched successfully (pid=\(pid))")
        
        Task { @MainActor in
            signal(SIGTERM, SIG_IGN)
            signal(SIGINT, SIG_IGN)
            
            let handler: () -> Void = {
                if application.isTerminated { return }
                kill(pid, SIGTERM)
                cleanup(socketPath, serverSocket)
                exit(0)
            }
            
            let term: DispatchSourceSignal = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
            term.setEventHandler(handler: handler)
            term.resume()
            termSource = term
            
            let intr: DispatchSourceSignal = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
            intr.setEventHandler(handler: handler)
            intr.resume()
            intSource = intr
            log("SIGTERM/SIGINT handlers registered")
        }
        
        DispatchQueue.global(qos: .background).async {
            let exitCode = startSocket()
            DispatchQueue.main.async {
                cleanup(socketPath, serverSocket)
                exit(exitCode)
            }
        }
    }
}

#endif

dispatchMain()
