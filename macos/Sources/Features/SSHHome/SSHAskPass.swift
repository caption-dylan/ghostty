import Darwin
import Foundation

/// Short-lived, one-connection credential broker. No password in argv, environment,
/// files, terminal input or logs. The same signed app executable serves as the helper.
enum SSHAskPass {
    private static let launchFlag = "--ghostty-ssh-launch"
    private static let socketVariable = "GHOSTTY_SSH_ASKPASS_SOCKET"
    private static let ssh = "/usr/bin/ssh"

    private static func executablePath() -> String? {
        Bundle.main.executableURL?.resolvingSymlinksInPath().path
    }

    /// A host must already be present in a local known_hosts database. OpenSSH
    /// still performs the actual host-key verification with strict checking.
    static func hasKnownHost(_ server: SSHServer) -> Bool {
        guard server.authentication == .password, server.validationError == nil,
              !server.username.isEmpty else { return false }
        let target = server.port == 22 ? server.host : "[\(server.host)]:\(server.port)"
        let paths = [NSHomeDirectory() + "/.ssh/known_hosts",
                     NSHomeDirectory() + "/.ssh/known_hosts2",
                     "/etc/ssh/ssh_known_hosts", "/etc/ssh/ssh_known_hosts2"]
        for path in paths where FileManager.default.isReadableFile(atPath: path) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/ssh-keygen")
            process.arguments = ["-F", target, "-f", path]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            do {
                try process.run()
                process.waitUntilExit()
                if process.terminationStatus == 0 { return true }
            } catch { continue }
        }
        return false
    }

    /// The app creates the private socket before starting the native terminal.
    /// The helper first registers its PID, then execs OpenSSH in the same process.
    /// Only an AskPass child of that exact SSH process may redeem the password.
    static func prepare(server: SSHServer, password: String, settings: SSHPreferences) -> String? {
        guard let executable = executablePath(), let arguments = server.savedPasswordArguments(settings: settings),
              !password.isEmpty, password.utf8.count <= 1023,
              !password.contains("\n"), !password.contains("\r"), !password.contains("\0"),
              let encodedArguments = try? JSONEncoder().encode(arguments) else { return nil }
        let directory = "/tmp/gssh-" + UUID().uuidString.lowercased()
        guard mkdir(directory, 0o700) == 0 else { return nil }
        let path = directory + "/s"
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { _ = rmdir(directory); return nil }
        configure(fd)
        guard withAddress(path, { Darwin.bind(fd, $0, $1) }) == 0,
              chmod(path, 0o600) == 0, listen(fd, 2) == 0 else {
            _ = Darwin.close(fd)
            _ = unlink(path)
            _ = rmdir(directory)
            return nil
        }
        let owner = getpid()
        // OpenSSH versions differ in whether username and hostname are truncated.
        // Some normalize the hostname to lowercase; the user identity is never folded.
        let expectedPrompts = Set([server.host, server.host.lowercased()].flatMap { host in
            ["\(server.username)@\(host)'s password:",
             "\(server.username.prefix(30))@\(host.prefix(128))'s password:"]
        })
        DispatchQueue.global(qos: .userInitiated).async {
            defer {
                _ = Darwin.close(fd)
                _ = unlink(path)
                _ = rmdir(directory)
            }
            var sshPID: pid_t?
            let deadline = DispatchTime.now().uptimeNanoseconds + 60_000_000_000
            // At most two successful requests. Invalid peers never receive data.
            while DispatchTime.now().uptimeNanoseconds < deadline {
                let now = DispatchTime.now().uptimeNanoseconds
                guard now < deadline else { break }
                var event = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
                let remaining = Int32(min((deadline - now) / 1_000_000, 60_000))
                guard poll(&event, 1, remaining) > 0 else { break }
                let client = accept(fd, nil, nil)
                guard client >= 0 else { break }
                configure(client)
                defer { _ = Darwin.close(client) }
                guard let peer = peerPID(client), processPath(peer) == executable,
                      let request = receive(client, maximum: 1024),
                      let message = String(data: request, encoding: .utf8) else { continue }
                if sshPID == nil, message == "launch", isDescendant(peer, of: owner) {
                    // The launcher receives only the validated argv and replaces itself with ssh.
                    if send(client, encodedArguments) { sshPID = peer }
                } else if let sshPID, parentPID(peer) == sshPID,
                          processPath(sshPID) == ssh,
                          message.hasPrefix("password:"),
                          expectedPrompts.contains(String(message.dropFirst("password:".count))) {
                    // Never respond to host-key confirmations, MFA, keyboard-interactive,
                    // key passphrases or a second password request.
                    _ = send(client, Data((password + "\n").utf8))
                    return
                }
            }
        }
        return SSHServer.shellCommand([executable, launchFlag, path])
    }

    /// Called before ghostty_init or NSApplicationMain. Helper invocations never
    /// initialize the GUI, Zig core, Keychain or catalog.
    static func runHelperIfNeeded() -> Int32? {
        let arguments = CommandLine.arguments
        if arguments.count >= 2, arguments[1] == launchFlag {
            guard arguments.count == 3, let executable = executablePath(),
                  let response = exchange(path: arguments[2], request: "launch", executable: executable),
                  let sshArguments = try? JSONDecoder().decode([String].self, from: response),
                  sshArguments.first == ssh else { return 1 }
            guard setenv(socketVariable, arguments[2], 1) == 0,
                  setenv("SSH_ASKPASS", executable, 1) == 0,
                  setenv("SSH_ASKPASS_REQUIRE", "force", 1) == 0,
                  setenv("LC_ALL", "C", 1) == 0 else { return 1 }
            unsetenv("SSH_ASKPASS_PROMPT")
            var argv: [UnsafeMutablePointer<CChar>?] = sshArguments.map { strdup($0) }
            guard argv.allSatisfy({ $0 != nil }) else {
                argv.forEach { free($0) }
                return 1
            }
            argv.append(nil)
            _ = argv.withUnsafeMutableBufferPointer { execv(ssh, $0.baseAddress!) }
            argv.forEach { free($0) }
            return 1
        }
        guard let path = ProcessInfo.processInfo.environment[socketVariable],
              ProcessInfo.processInfo.environment["SSH_ASKPASS"] == executablePath() else { return nil }
        guard arguments.count == 2, let executable = executablePath(),
              processPath(getppid()) == ssh,
              [nil, "none"].contains(ProcessInfo.processInfo.environment["SSH_ASKPASS_PROMPT"]),
              let data = exchange(path: path,
                                  request: "password:" + arguments[1].trimmingCharacters(in: .whitespacesAndNewlines),
                                  executable: executable),
              !data.isEmpty else { return 1 }
        // OpenSSH reads this private stdout pipe; it is not terminal output.
        do {
            try FileHandle.standardOutput.write(contentsOf: data)
            return 0
        } catch { return 1 }
    }

    private static func exchange(path: String, request: String, executable: String) -> Data? {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { _ = Darwin.close(fd) }
        configure(fd)
        guard withAddress(path, { Darwin.connect(fd, $0, $1) }) == 0,
              let peer = peerPID(fd), processPath(peer) == executable,
              send(fd, Data(request.utf8)) else { return nil }
        _ = shutdown(fd, SHUT_WR)
        return receive(fd, maximum: 32_768)
    }

    private static func configure(_ fd: Int32) {
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        var noSignal: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
        var timeout = timeval(tv_sec: 3, tv_usec: 0)
        let size = socklen_t(MemoryLayout<timeval>.size)
        _ = setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, size)
        _ = setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, size)
    }

    private static func withAddress(_ path: String,
                                    _ body: (UnsafePointer<sockaddr>, socklen_t) -> Int32) -> Int32 {
        var address = sockaddr_un()
        let bytes = Array(path.utf8CString)
        guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { return -1 }
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            for (index, byte) in bytes.enumerated() { buffer[index] = UInt8(bitPattern: byte) }
        }
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                body($0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
    }

    private static func peerPID(_ fd: Int32) -> pid_t? {
        var uid = uid_t()
        var gid = gid_t()
        var pid = pid_t()
        var size = socklen_t(MemoryLayout<pid_t>.size)
        guard getpeereid(fd, &uid, &gid) == 0, uid == getuid(),
              getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &pid, &size) == 0, pid > 0 else { return nil }
        return pid
    }

    private static func processPath(_ pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4096)
        let length = buffer.withUnsafeMutableBufferPointer {
            proc_pidpath(pid, $0.baseAddress, UInt32($0.count))
        }
        guard length > 0 else { return nil }
        return URL(fileURLWithPath: String(cString: buffer)).resolvingSymlinksInPath().path
    }

    private static func parentPID(_ pid: pid_t) -> pid_t? {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        let result = mib.withUnsafeMutableBufferPointer {
            sysctl($0.baseAddress, UInt32($0.count), &info, &size, nil, 0)
        }
        return result == 0 && size > 0 ? info.kp_eproc.e_ppid : nil
    }

    private static func isDescendant(_ pid: pid_t, of owner: pid_t) -> Bool {
        var current = pid
        for _ in 0..<32 {
            if current == owner { return true }
            guard let parent = parentPID(current), parent > 1, parent != current else { return false }
            current = parent
        }
        return false
    }

    private static func send(_ fd: Int32, _ data: Data) -> Bool {
        data.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return false }
            var offset = 0
            while offset < bytes.count {
                let count = Darwin.write(fd, base.advanced(by: offset), bytes.count - offset)
                if count < 0 && errno == EINTR { continue }
                guard count > 0 else { return false }
                offset += count
            }
            return true
        }
    }

    private static func receive(_ fd: Int32, maximum: Int) -> Data? {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = buffer.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
            if count < 0 && errno == EINTR { continue }
            if count == 0 { return data }
            guard count > 0, data.count + count <= maximum else { return nil }
            data.append(contentsOf: buffer.prefix(count))
        }
    }
}
