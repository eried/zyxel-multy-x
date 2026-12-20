import Foundation

#if canImport(FlutterMacOS)
import FlutterMacOS
#endif

// macOS port of the Kotlin XMPP bridge in
// android/app/src/main/kotlin/cl/ried/multyx/multy_mobile/MainActivity.kt.
//
// Same channel, same single method (`sendZapi`), same argument keys, same
// return value (unwrapped data_model string) and the same error contract
// (code "xmpp_error", message = one-liner, details = stack). Protocol steps,
// timeouts and message framing are a line-by-line mirror of Kotlin so any
// Dart caller can swap transports blind.
//
// Why CFStream and not Network.framework: the Zyxel broker needs STARTTLS
// (plain XMPP first, then a TLS upgrade on the same socket). NWConnection
// cannot add TLS to a connection that is already open; CFStream can, by
// setting kCFStreamPropertySSLSettings after <proceed>. The legacy
// TLS_RSA_WITH_AES_256_CBC_SHA suite is in the CFNetwork default list, so
// it negotiates without an explicit cipher override.

#if canImport(FlutterMacOS)
enum XmppBridge {
  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "cl.ried.multyx/xmpp",
      binaryMessenger: registrar.messenger
    )
    channel.setMethodCallHandler { call, result in
      guard call.method == "sendZapi" else {
        result(FlutterMethodNotImplemented)
        return
      }
      let args = call.arguments as? [String: Any] ?? [:]
      Thread.detachNewThread {
        do {
          let reply = try ZyxelXmpp.sendZapi(
            xmppUser: args["user"] as? String ?? "",
            xmppPassword: args["password"] as? String ?? "",
            routerJid: args["routerJid"] as? String ?? "",
            authToken: args["authToken"] as? String ?? "",
            cloudId: args["cloudId"] as? String ?? "",
            zapiJson: args["zapiJson"] as? String ?? "",
            mockHost: args["mockHost"] as? String,
            mockPort: (args["mockPort"] as? NSNumber)?.intValue
          )
          DispatchQueue.main.async { result(reply) }
        } catch {
          let xe = error as? XmppError
          let message = xe?.message ?? "\(error)"
          let details = xe?.stack ?? Thread.callStackSymbols.joined(separator: "\n")
          DispatchQueue.main.async {
            result(FlutterError(code: "xmpp_error", message: message, details: details))
          }
        }
      }
    }
  }
}
#endif

struct XmppError: Error, CustomStringConvertible {
  let message: String
  /// Captured where the error is created (the throw site), so Flutter's
  /// `details` carries the same thing Kotlin's e.stackTraceToString() does
  /// rather than the generic catch-site stack.
  let stack: String

  init(message: String) {
    self.message = message
    self.stack = Thread.callStackSymbols.dropFirst().joined(separator: "\n")
  }

  var description: String { message }
}

enum ZyxelXmpp {
  static let host = "xmpp.zyxel.com"
  static let port = 443

  // ─── Socket plumbing ────────────────────────────────────────────────────

  final class Conn {
    let input: InputStream
    let output: OutputStream
    let readTimeoutMs: Int = 15_000

    init(host: String, port: Int, connectTimeoutMs: Int) throws {
      var i: InputStream?
      var o: OutputStream?
      Stream.getStreamsToHost(withName: host, port: port, inputStream: &i, outputStream: &o)
      guard let input = i, let output = o else {
        throw XmppError(message: "failed to connect to /\(host) (port \(port)): no streams")
      }
      self.input = input
      self.output = output
      input.open()
      output.open()
      let deadline = Date().addingTimeInterval(Double(connectTimeoutMs) / 1000)
      while Date() < deadline {
        if let e = input.streamError ?? output.streamError {
          throw XmppError(
            message: "failed to connect to /\(host) (port \(port)): \(e.localizedDescription)")
        }
        if input.streamStatus == .open && output.streamStatus == .open { return }
        usleep(10_000)
      }
      close()
      throw XmppError(
        message: "failed to connect to /\(host) (port \(port)) after \(connectTimeoutMs)ms")
    }

    func startTls(peerName: String) {
      // Accept-all trust, as Kotlin does: the broker cert does not chain to
      // anything worth pinning. SNI = host.
      let settings: [String: Any] = [
        kCFStreamSSLValidatesCertificateChain as String: false,
        kCFStreamSSLPeerName as String: peerName,
        kCFStreamSSLLevel as String: kCFStreamSocketSecurityLevelNegotiatedSSL,
      ]
      let key = Stream.PropertyKey(kCFStreamPropertySSLSettings as String)
      input.setProperty(settings, forKey: key)
      output.setProperty(settings, forKey: key)
    }

    func write(_ s: String) throws {
      let bytes = Array(s.utf8)
      var off = 0
      let deadline = Date().addingTimeInterval(Double(readTimeoutMs) / 1000)
      while off < bytes.count {
        if let e = output.streamError {
          throw XmppError(message: "write failed: \(e.localizedDescription)")
        }
        guard Date() < deadline else { throw XmppError(message: "write timeout") }
        if !output.hasSpaceAvailable { usleep(5_000); continue }
        let n = bytes[off...].withUnsafeBufferPointer {
          output.write($0.baseAddress!, maxLength: $0.count)
        }
        if n < 0 {
          throw XmppError(
            message: "write failed: \(output.streamError?.localizedDescription ?? "unknown")")
        }
        off += n
      }
    }

    /// Mirrors Kotlin drain(): read until `want` appears or the deadline
    /// passes; return whatever was read either way.
    func drain(until want: (Data) -> Bool, timeoutMs: Int) -> Data {
      var buf = Data()
      let deadline = Date().addingTimeInterval(Double(timeoutMs) / 1000)
      var chunk = [UInt8](repeating: 0, count: 65536)
      while Date() < deadline {
        if input.streamStatus == .atEnd || input.streamStatus == .error
          || input.streamStatus == .closed
        {
          break
        }
        if !input.hasBytesAvailable { usleep(5_000); continue }
        let n = input.read(&chunk, maxLength: chunk.count)
        if n < 0 { break }
        if n > 0 {
          buf.append(chunk, count: n)
          if want(buf) { return buf }
        }
      }
      return buf
    }

    func drain(_ marker: String, timeoutMs: Int) -> Data {
      let needle = Data(marker.utf8)
      return drain(until: { $0.range(of: needle) != nil }, timeoutMs: timeoutMs)
    }

    #if DEBUG
      private static var loggedCipher = false
      private static let loggedCipherLock = NSLock()

      /// Debug-only: log the negotiated TLS suite once per process. We rely
      /// on the CFNetwork default list still offering AES256-SHA (the only
      /// suite the Zyxel broker speaks); if an OS update drops it, the
      /// handshake fails and this line shows what changed.
      func logNegotiatedCipherOnce() {
        let first = Conn.loggedCipherLock.withLock { () -> Bool in
          defer { Conn.loggedCipher = true }
          return !Conn.loggedCipher
        }
        guard first else { return }
        // The SecureTransport getters are deprecated. Calling them through a
        // protocol whose witness is itself deprecated keeps the build free of
        // deprecation warnings without hiding them anywhere else.
        (self as NegotiatedCipherLogging).logNegotiatedCipher()
      }

      @available(macOS, deprecated: 10.15)
      func logNegotiatedCipher() {
        let key = Stream.PropertyKey(kCFStreamPropertySSLContext as String)
        guard let any = input.property(forKey: key) else {
          NSLog("[XmppBridge] TLS: no SSL context on stream")
          return
        }
        let ctx = any as! SSLContext
        var suite: SSLCipherSuite = 0
        var proto: SSLProtocol = .sslProtocolUnknown
        SSLGetNegotiatedCipher(ctx, &suite)
        SSLGetNegotiatedProtocolVersion(ctx, &proto)
        let name = suite == SSLCipherSuite(TLS_RSA_WITH_AES_256_CBC_SHA)
          ? "TLS_RSA_WITH_AES_256_CBC_SHA" : String(format: "0x%04X", suite)
        NSLog("[XmppBridge] TLS negotiated cipher=%@ protocol=%d", name, proto.rawValue)
      }
    #endif

    func close() {
      input.close()
      output.close()
    }
  }

  // ─── Protocol ───────────────────────────────────────────────────────────

  static func streamOpen(_ host: String) -> String {
    "<?xml version='1.0'?>"
      + "<stream:stream to='\(host)' xmlns='jabber:client' "
      + "xmlns:stream='http://etherx.jabber.org/streams' version='1.0'>"
  }

  static func xmlEscape(_ s: String) -> String {
    s.replacingOccurrences(of: "&", with: "&amp;")
      .replacingOccurrences(of: "<", with: "&lt;")
      .replacingOccurrences(of: ">", with: "&gt;")
      .replacingOccurrences(of: "\"", with: "&quot;")
  }

  static func shortUuid(_ n: Int) -> String {
    String(UUID().uuidString.lowercased().prefix(n))
  }

  static func utf8(_ d: Data) -> String { String(decoding: d, as: UTF8.self) }

  static func sendZapi(
    xmppUser: String,
    xmppPassword: String,
    routerJid: String,
    authToken: String,
    cloudId: String,
    zapiJson: String,
    mockHost: String?,
    mockPort: Int?
  ) throws -> String {
    let host = mockHost ?? Self.host
    let port = mockPort ?? Self.port
    let useTls = mockHost == nil

    // Kotlin forces IPv4; resolve to a literal IPv4 address when possible.
    let connectHost = resolveIPv4(host) ?? host
    let c = try Conn(host: connectHost, port: port, connectTimeoutMs: 10_000)
    defer { c.close() }

    if useTls {
      try c.write(streamOpen(host))
      _ = c.drain("</stream:features>", timeoutMs: 6_000)
      try c.write("<starttls xmlns='urn:ietf:params:xml:ns:xmpp-tls'/>")
      let proceed = c.drain("<proceed", timeoutMs: 6_000)
      guard utf8(proceed).contains("<proceed") else {
        throw XmppError(message: "STARTTLS: no <proceed>")
      }
      c.startTls(peerName: host)
    }

    try c.write(streamOpen(host))
    _ = c.drain("</stream:features>", timeoutMs: 6_000)
    #if DEBUG
      if useTls { c.logNegotiatedCipherOnce() }
    #endif

    var plain = Data([0])
    plain.append(Data(xmppUser.utf8))
    plain.append(0)
    plain.append(Data(xmppPassword.utf8))
    let auth = plain.base64EncodedString()
    try c.write("<auth xmlns='urn:ietf:params:xml:ns:xmpp-sasl' mechanism='PLAIN'>\(auth)</auth>")
    let sasl = utf8(c.drain("<success", timeoutMs: 6_000))
    guard sasl.contains("<success") else {
      throw XmppError(message: "SASL failed: " + String(sasl.prefix(300)))
    }

    try c.write(streamOpen(host))
    _ = c.drain("</stream:features>", timeoutMs: 6_000)

    let resource = "multyctl-\(shortUuid(6))"
    try c.write(
      "<iq id='b1' type='set'><bind xmlns='urn:ietf:params:xml:ns:xmpp-bind'>"
        + "<resource>\(xmlEscape(resource))</resource></bind></iq>")
    _ = c.drain("id='b1'", timeoutMs: 5_000)

    try c.write("<iq id='s1' type='set'><session xmlns='urn:ietf:params:xml:ns:xmpp-session'/></iq>")
    _ = c.drain("id='s1'", timeoutMs: 5_000)
    try c.write("<presence/>")
    usleep(300_000)

    let thread = "t-\(shortUuid(10))"
    let msg =
      "<message to='\(xmlEscape(routerJid))' type='normal' xml:lang='en'>"
      + "<thread>\(xmlEscape(thread))</thread>"
      + "<x xmlns='jabber:x:data' type='submit'>"
      + "<title>app_send_data_model</title>"
      + "<field type='hidden' var='authentication_token'><value>\(xmlEscape(authToken))</value></field>"
      + "<field type='hidden' var='cloud_id'><value>\(xmlEscape(cloudId))</value></field>"
      + "<field type='text-single' var='data_model'><value><![CDATA[\(zapiJson)]]></value></field>"
      + "<field type='hidden' var='timeout'><value>120</value></field>"
      + "<field type='hidden' var='api_version'><value>2</value></field>"
      + "<field type='hidden' var='total'><value>1</value></field>"
      + "<field type='hidden' var='number'><value>1</value></field>"
      + "</x></message>"
    try c.write(msg)

    // 60 s, reading past presence and router-originated stanzas until the
    // data_model field and its enclosing </message> have both arrived.
    let sq = Data("var='data_model'".utf8)
    let dq = Data("var=\"data_model\"".utf8)
    let end = Data("</message>".utf8)
    let reply = utf8(
      c.drain(
        until: { buf in
          (buf.range(of: sq) != nil || buf.range(of: dq) != nil) && buf.range(of: end) != nil
        }, timeoutMs: 60_000))

    let re = try NSRegularExpression(
      pattern: "var=['\"]data_model['\"]\\s*>\\s*<value>(.*?)</value>",
      options: [.dotMatchesLineSeparators])
    let ns = reply as NSString
    guard let m = re.firstMatch(in: reply, range: NSRange(location: 0, length: ns.length)) else {
      throw XmppError(message: "no data_model in reply: " + String(reply.prefix(600)))
    }
    let raw = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
    try? c.write("</stream:stream>")
    return htmlUnescape(raw)
  }

  static func resolveIPv4(_ host: String) -> String? {
    var hints = addrinfo()
    hints.ai_family = AF_INET
    hints.ai_socktype = SOCK_STREAM
    var res: UnsafeMutablePointer<addrinfo>?
    guard getaddrinfo(host, nil, &hints, &res) == 0, let first = res else { return nil }
    defer { freeaddrinfo(res) }
    var buf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
    guard
      getnameinfo(
        first.pointee.ai_addr, first.pointee.ai_addrlen, &buf, socklen_t(buf.count), nil, 0,
        NI_NUMERICHOST) == 0
    else { return nil }
    return String(cString: buf)
  }

  static func htmlUnescape(_ s: String) -> String {
    let chars = Array(s)
    var out = ""
    out.reserveCapacity(chars.count)
    var i = 0
    while i < chars.count {
      let c = chars[i]
      if c == "&", let semi = chars[(i + 1)...].firstIndex(of: ";") {
        let ent = String(chars[(i + 1)..<semi])
        var rep: String?
        switch ent {
        case "amp": rep = "&"
        case "lt": rep = "<"
        case "gt": rep = ">"
        case "quot": rep = "\""
        case "apos": rep = "'"
        default:
          if ent.hasPrefix("#x") || ent.hasPrefix("#X") {
            if let cp = UInt32(ent.dropFirst(2), radix: 16), let u = Unicode.Scalar(cp) {
              rep = String(Character(u))
            }
          } else if ent.hasPrefix("#") {
            if let cp = UInt32(ent.dropFirst(1)), let u = Unicode.Scalar(cp) {
              rep = String(Character(u))
            }
          }
        }
        if let r = rep {
          out += r
          i = semi + 1
          continue
        }
      }
      out.append(c)
      i += 1
    }
    return out
  }
}

#if DEBUG
  private protocol NegotiatedCipherLogging { func logNegotiatedCipher() }
  extension ZyxelXmpp.Conn: NegotiatedCipherLogging {}
#endif
