import AppKit

/// The control socket. `rejig <command>` sends one line, `{"command": "focus left", "caller": <pid>}`, and
/// gets back `{"ok": true, "out": "..."}` once the command has finished. `events` keeps the connection open
/// and receives one event per line.
///
/// Only the current user can connect.
enum Socket {
  static let path = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Application Support/rejig/server.sock").path

  static func open() -> Int32 {
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    var on: Int32 = 1
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))  // return an error instead of raising SIGPIPE
    return fd
  }

  static func attach(_ fd: Int32, _ call: (Int32, UnsafePointer<sockaddr>?, socklen_t) -> Int32) -> Bool {
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    withUnsafeMutableBytes(of: &address.sun_path) { to in
      to.copyBytes(from: path.utf8.prefix(to.count - 1))
    }
    return withUnsafePointer(to: &address) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { call(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
    } == 0
  }

  static func line(_ fd: Int32) -> Data {
    var data = Data()
    var chunk = [UInt8](repeating: 0, count: 65536)
    while !data.contains(10) {
      let n = read(fd, &chunk, chunk.count)
      if n <= 0 { break }
      data.append(contentsOf: chunk[0..<n])
    }
    return data
  }

  @discardableResult static func send(_ fd: Int32, _ object: [String: Any]) -> Bool {
    guard var data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return false }
    data.append(10)
    return data.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) } == data.count
  }

  private static func answer(_ fd: Int32) -> (ok: Bool, out: String)? {
    var wait = timeval(tv_sec: 30, tv_usec: 0)
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
    guard let answer = (try? JSONSerialization.jsonObject(with: line(fd))) as? [String: Any] else { return nil }
    return (answer["ok"] as? Bool ?? false, answer["out"] as? String ?? "")
  }

  /// Returns nil if the app isn't running or doesn't answer.
  static func ask(_ command: String) -> (ok: Bool, out: String)? {
    let fd = open()
    defer { close(fd) }
    guard attach(fd, connect) else { return nil }
    send(fd, ["command": command])
    return answer(fd)
  }

  static func call(_ command: String) -> Never {
    let fd = open()
    guard attach(fd, connect) else {
      fputs("rejig is not running\n", stderr)
      exit(1)
    }
    send(fd, ["command": command, "caller": Int(getppid())])
    if command == "events" || command == "subscribe" {
      var chunk = [UInt8](repeating: 0, count: 65536)
      while case let n = read(fd, &chunk, chunk.count), n > 0 { fwrite(chunk, 1, n, stdout); fflush(stdout) }
      exit(0)
    }
    guard let (ok, out) = answer(fd) else {
      fputs("no answer from Rejig\n", stderr)
      exit(1)
    }
    if !out.isEmpty { fputs(out + "\n", ok ? stdout : stderr) }
    exit(ok ? 0 : 1)
  }
}

final class Server {
  typealias Handler = (_ command: String, _ caller: pid_t, _ reply: @escaping (Bool, String) -> Void) -> Void
  private var source: DispatchSourceRead?
  private var subscribers: [Int32] = []

  /// Returns an error message on failure.
  func start(_ handle: @escaping Handler) -> String? {
    try? FileManager.default.createDirectory(
      atPath: (Socket.path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    unlink(Socket.path)  // a second instance takes over the socket
    let fd = Socket.open()
    guard Socket.attach(fd, bind), listen(fd, 16) == 0 else { return String(cString: strerror(errno)) }
    chmod(Socket.path, 0o600)
    let s = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
    s.setEventHandler { [unowned self] in self.accept(fd, handle) }
    s.resume()
    source = s
    return nil
  }

  private func accept(_ listener: Int32, _ handle: @escaping Handler) {
    let fd = Darwin.accept(listener, nil, nil)
    guard fd >= 0 else { return }
    var on: Int32 = 1
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    var patience = timeval(tv_sec: 5, tv_usec: 0)
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &patience, socklen_t(MemoryLayout<timeval>.size))
    var peer = xucred()
    var size = socklen_t(MemoryLayout<xucred>.size)
    guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERCRED, &peer, &size) == 0, peer.cr_uid == getuid() else {
      close(fd)
      return
    }
    // A slow client can't block the app.
    DispatchQueue.global(qos: .userInitiated).async {
      var wait = timeval(tv_sec: 2, tv_usec: 0)
      setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
      let request = (try? JSONSerialization.jsonObject(with: Socket.line(fd))) as? [String: Any]
      DispatchQueue.main.async {
        guard let command = request?["command"] as? String else {
          Socket.send(fd, ["ok": false, "out": "expected {\"command\": \"...\"}"])
          close(fd)
          return
        }
        if command == "events" || command == "subscribe" {
          _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
          self.subscribers.append(fd)
          return
        }
        handle(command, (request?["caller"] as? Int).flatMap(pid_t.init(exactly:)) ?? 0) { ok, out in
          DispatchQueue.global(qos: .userInitiated).async {
            Socket.send(fd, ["ok": ok, "out": out])
            close(fd)
          }
        }
      }
    }
  }

  var heard: Bool { !subscribers.isEmpty }

  /// Drops subscribers that are gone or can't keep up.
  func emit(_ event: [String: Any]) {
    subscribers = subscribers.filter { fd in
      if Socket.send(fd, event) { return true }
      close(fd)
      return false
    }
  }
}
