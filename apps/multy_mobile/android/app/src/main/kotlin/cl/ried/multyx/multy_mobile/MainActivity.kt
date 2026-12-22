package cl.ried.multyx.multy_mobile

import android.os.Handler
import android.os.Looper
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.net.Inet4Address
import java.net.InetAddress
import java.net.Socket
import java.security.cert.X509Certificate
import java.util.UUID
import javax.net.ssl.SSLContext
import javax.net.ssl.SSLSocket
import javax.net.ssl.TrustManager
import javax.net.ssl.X509TrustManager

class MainActivity : FlutterActivity() {

    // Zyxel's XMPP server only speaks TLS 1.2 with RSA-SHA1 (`AES256-SHA`),
    // which modern Dart (BoringSSL) refuses to negotiate even on Android.
    // We do the TLS + XMPP dance in Kotlin so we can set enabled ciphers
    // explicitly and keep Dart dependency-free.
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger,
            "cl.ried.multyx/xmpp").setMethodCallHandler { call, result ->
            when (call.method) {
                "sendZapi" -> {
                    val args = call.arguments as Map<*, *>
                    val main = Handler(Looper.getMainLooper())
                    Thread {
                        try {
                            val reply = sendZapi(
                                xmppUser = args["user"] as String,
                                xmppPassword = args["password"] as String,
                                routerJid = args["routerJid"] as String,
                                authToken = args["authToken"] as String,
                                cloudId = args["cloudId"] as String,
                                zapiJson = args["zapiJson"] as String,
                                mockHost = args["mockHost"] as String?,
                                mockPort = (args["mockPort"] as Number?)?.toInt(),
                            )
                            main.post { result.success(reply) }
                        } catch (e: Throwable) {
                            main.post { result.error("xmpp_error", e.message, e.stackTraceToString()) }
                        }
                    }.start()
                }
                // Give up on the request in flight: closing the socket
                // makes its blocked read fail at once. Used when a write
                // is known to cut its own connection (a NAT reload).
                "abort" -> {
                    Thread {
                        try { liveConn?.socket?.close() } catch (_: Throwable) {}
                    }.start()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }
}

// ─── XMPP over Zyxel cloud, native-TLS variant ──────────────────────────────
// Returns the unwrapped data_model JSON string from the router's reply.

private const val HOST = "xmpp.zyxel.com"
private const val PORT = 443
private const val LEGACY_CIPHER = "TLS_RSA_WITH_AES_256_CBC_SHA"

private fun legacyTlsSocket(plain: Socket, host: String = HOST, port: Int = PORT): SSLSocket {
    val ctx = SSLContext.getInstance("TLSv1.2")
    val trust = arrayOf<TrustManager>(object : X509TrustManager {
        override fun checkClientTrusted(c: Array<X509Certificate>?, a: String?) {}
        override fun checkServerTrusted(c: Array<X509Certificate>?, a: String?) {}
        override fun getAcceptedIssuers() = arrayOf<X509Certificate>()
    })
    ctx.init(null, trust, null)
    val f = ctx.socketFactory
    val s = f.createSocket(plain, host, port, true) as SSLSocket
    s.useClientMode = true
    s.enabledProtocols = arrayOf("TLSv1.2")
    // Explicitly enable the one cipher Zyxel supports.
    val available = s.supportedCipherSuites.toSet()
    val want = listOf(LEGACY_CIPHER, "SSL_RSA_WITH_AES_256_CBC_SHA")
        .filter { available.contains(it) }
    require(want.isNotEmpty()) {
        "Device TLS stack does not list $LEGACY_CIPHER as supported. Supported: ${s.supportedCipherSuites.joinToString()}"
    }
    s.enabledCipherSuites = want.toTypedArray()
    s.startHandshake()
    return s
}

private fun drain(input: java.io.InputStream, want: ByteArray, timeoutMs: Int): ByteArray {
    val buf = ByteArrayOutputStream()
    val deadline = System.currentTimeMillis() + timeoutMs
    val chunk = ByteArray(65536)
    while (System.currentTimeMillis() < deadline) {
        val n = try { input.read(chunk) } catch (e: java.net.SocketTimeoutException) { 0 }
        if (n < 0) break
        if (n > 0) {
            buf.write(chunk, 0, n)
            val bytes = buf.toByteArray()
            if (containsSubarray(bytes, want)) return bytes
        }
    }
    return buf.toByteArray()
}

/// Reply-path variant of drain(): keep reading XMPP stanzas until one
/// of them carries `data_model`. The Zyxel server interleaves presence
/// and router-side `<message>` stanzas with the reply; older callers
/// stopped at the first `</message>` and then errored with "no
/// data_model in reply: <presence …>" whenever presence showed up
/// before the real response. Any single read that returns an empty
/// `data_model` field counts as finished — the regex that later parses
/// the value tolerates it.
private fun drainForDataModel(input: java.io.InputStream, timeoutMs: Int): ByteArray {
    val buf = ByteArrayOutputStream()
    val deadline = System.currentTimeMillis() + timeoutMs
    val chunk = ByteArray(65536)
    val dataModelMarker = "var='data_model'".toByteArray(Charsets.UTF_8)
    val dataModelMarkerDq = "var=\"data_model\"".toByteArray(Charsets.UTF_8)
    while (System.currentTimeMillis() < deadline) {
        val n = try { input.read(chunk) } catch (e: java.net.SocketTimeoutException) { 0 }
        if (n < 0) break
        if (n > 0) {
            buf.write(chunk, 0, n)
            val bytes = buf.toByteArray()
            if (containsSubarray(bytes, dataModelMarker) ||
                containsSubarray(bytes, dataModelMarkerDq)) {
                // Wait for the enclosing </message> that carries this field
                // so we have the full value before the regex runs over it.
                if (containsSubarray(bytes, "</message>".toByteArray())) return bytes
            }
        }
    }
    return buf.toByteArray()
}

private fun containsSubarray(hay: ByteArray, needle: ByteArray): Boolean {
    outer@ for (i in 0..hay.size - needle.size) {
        for (j in needle.indices) if (hay[i + j] != needle[j]) continue@outer
        return true
    }
    return false
}

private fun streamOpen(host: String = HOST): ByteArray = (
    "<?xml version='1.0'?>" +
    "<stream:stream to='$host' xmlns='jabber:client' " +
    "xmlns:stream='http://etherx.jabber.org/streams' version='1.0'>"
).toByteArray(Charsets.UTF_8)

private fun xmlEscape(s: String) = s
    .replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")
    .replace("\"", "&quot;")

// One signed-in XMPP stream, kept open between requests. Opening one
// costs about 2 s (TCP, STARTTLS, SASL, bind) against roughly 3 s for
// the router's own answer, so screens that ask several things in a
// row get noticeably faster when they share it.
private class XmppConn(
    val key: String,
    val socket: Socket,
    val tin: java.io.InputStream,
    val tout: java.io.OutputStream,
) {
    var lastUsed = System.currentTimeMillis()
    fun close() {
        try { tout.write("</stream:stream>".toByteArray()); tout.flush() } catch (_: Throwable) {}
        try { socket.close() } catch (_: Throwable) {}
    }
}

private const val IDLE_CLOSE_MS = 45_000L
private val connLock = Any()
@Volatile private var liveConn: XmppConn? = null
private val idleHandler = Handler(Looper.getMainLooper())
private val idleClose = Runnable {
    Thread {
        synchronized(connLock) {
            val c = liveConn
            if (c != null && System.currentTimeMillis() - c.lastUsed >= IDLE_CLOSE_MS) {
                c.close(); liveConn = null
            }
        }
    }.start()
}

private fun dropConn() {
    liveConn?.close()
    liveConn = null
}

/// True when the server still answers on [c]. Any reply to the ping,
/// result or error, proves the stream is alive; this also swallows
/// stanzas (presence, router chatter) that arrived while it sat idle.
private fun alive(c: XmppConn): Boolean = try {
    val id = "p-${UUID.randomUUID().toString().take(8)}"
    c.tout.write("<iq id='$id' type='get'><ping xmlns='urn:xmpp:ping'/></iq>".toByteArray())
    c.tout.flush()
    val got = drain(c.tin, id.toByteArray(), 2_500).toString(Charsets.UTF_8)
    got.contains(id)
} catch (_: Throwable) { false }

private fun openConn(
    key: String,
    xmppUser: String,
    xmppPassword: String,
    mockHost: String?,
    mockPort: Int?,
): XmppConn {
    val host = mockHost ?: HOST
    val port = mockPort ?: PORT
    val useTls = mockHost == null
    // Resolve host explicitly to IPv4 to avoid IPv6 surprises.
    val addr: InetAddress = InetAddress.getAllByName(host).firstOrNull { it is Inet4Address }
        ?: InetAddress.getByName(host)
    val plain = Socket()
    try {
        plain.connect(java.net.InetSocketAddress(addr, port), 10_000)
        plain.soTimeout = 15_000
        val out = plain.getOutputStream()
        val inp = plain.getInputStream()

        // mock mode: skip STARTTLS and run the XMPP stream in plain text
        // over the loopback / LAN socket. The Zyxel broker on the real
        // cloud still requires STARTTLS + AES256-SHA, so this branch only
        // runs when integration tests point us at mock_zyxel.
        val tout: java.io.OutputStream
        val tin: java.io.InputStream
        if (useTls) {
            out.write(streamOpen(host)); out.flush()
            drain(inp, "</stream:features>".toByteArray(), 6_000)
            out.write("<starttls xmlns='urn:ietf:params:xml:ns:xmpp-tls'/>".toByteArray()); out.flush()
            val proceed = drain(inp, "<proceed".toByteArray(), 6_000)
            require(proceed.toString(Charsets.UTF_8).contains("<proceed")) { "STARTTLS: no <proceed>" }

            val tls = legacyTlsSocket(plain, host, port)
            tls.soTimeout = 15_000
            tout = tls.outputStream
            tin = tls.inputStream
        } else {
            tout = out
            tin = inp
        }

        tout.write(streamOpen(host)); tout.flush()
        drain(tin, "</stream:features>".toByteArray(), 6_000)

        val auth = android.util.Base64.encodeToString(
            byteArrayOf(0) + xmppUser.toByteArray() + byteArrayOf(0) + xmppPassword.toByteArray(),
            android.util.Base64.NO_WRAP,
        )
        tout.write(
            "<auth xmlns='urn:ietf:params:xml:ns:xmpp-sasl' mechanism='PLAIN'>$auth</auth>"
                .toByteArray()
        ); tout.flush()
        val sasl = drain(tin, "<success".toByteArray(), 6_000)
        require(sasl.toString(Charsets.UTF_8).contains("<success")) {
            "SASL failed: " + sasl.toString(Charsets.UTF_8).take(300)
        }

        tout.write(streamOpen(host)); tout.flush()
        drain(tin, "</stream:features>".toByteArray(), 6_000)

        val resource = "multyctl-${UUID.randomUUID().toString().take(6)}"
        tout.write(
            ("<iq id='b1' type='set'><bind xmlns='urn:ietf:params:xml:ns:xmpp-bind'>" +
                "<resource>${xmlEscape(resource)}</resource></bind></iq>").toByteArray()
        ); tout.flush()
        drain(tin, "id='b1'".toByteArray(), 5_000)

        tout.write(
            "<iq id='s1' type='set'><session xmlns='urn:ietf:params:xml:ns:xmpp-session'/></iq>"
                .toByteArray()
        ); tout.flush()
        drain(tin, "id='s1'".toByteArray(), 5_000)
        tout.write("<presence/>".toByteArray()); tout.flush()
        Thread.sleep(300)
        return XmppConn(key, plain, tin, tout)
    } catch (e: Throwable) {
        try { plain.close() } catch (_: Throwable) {}
        throw e
    }
}

private fun sendZapi(
    xmppUser: String,
    xmppPassword: String,
    routerJid: String,
    authToken: String,
    cloudId: String,
    zapiJson: String,
    mockHost: String?,
    mockPort: Int?,
): String = synchronized(connLock) {
    val t0 = System.currentTimeMillis()
    val key = "$xmppUser@${mockHost ?: HOST}:${mockPort ?: PORT}"
    var conn = liveConn
    // Reuse only a stream that has just proven it is alive. A request
    // written to a dead socket would leave us not knowing whether the
    // router got it, and writes must never be sent twice.
    val reused = conn != null && conn.key == key &&
        t0 - conn.lastUsed < IDLE_CLOSE_MS && alive(conn)
    if (!reused) {
        dropConn()
        conn = openConn(key, xmppUser, xmppPassword, mockHost, mockPort)
        liveConn = conn
    }
    val c = conn!!
    val tReady = System.currentTimeMillis() - t0
    try {
        val thread = "t-${UUID.randomUUID().toString().take(10)}"
        val msg = (
            "<message to='${xmlEscape(routerJid)}' type='normal' xml:lang='en'>" +
                "<thread>${xmlEscape(thread)}</thread>" +
                "<x xmlns='jabber:x:data' type='submit'>" +
                "<title>app_send_data_model</title>" +
                "<field type='hidden' var='authentication_token'><value>${xmlEscape(authToken)}</value></field>" +
                "<field type='hidden' var='cloud_id'><value>${xmlEscape(cloudId)}</value></field>" +
                "<field type='text-single' var='data_model'><value><![CDATA[$zapiJson]]></value></field>" +
                "<field type='hidden' var='timeout'><value>120</value></field>" +
                "<field type='hidden' var='api_version'><value>2</value></field>" +
                "<field type='hidden' var='total'><value>1</value></field>" +
                "<field type='hidden' var='number'><value>1</value></field>" +
                "</x></message>"
        ).toByteArray()
        c.tout.write(msg); c.tout.flush()

        // Reply timeout 60 s and reads past non-reply stanzas (presence,
        // router-originated messages). Port-forward and firewall writes
        // reload iptables and routinely take > 30 s to come back.
        val reply = drainForDataModel(c.tin, 60_000).toString(Charsets.UTF_8)
        val m = Regex("var=['\"]data_model['\"]\\s*>\\s*<value>(.*?)</value>",
            RegexOption.DOT_MATCHES_ALL).find(reply)
            ?: throw IllegalStateException(
                "no data_model in reply: " + reply.take(600))
        val raw = m.groupValues[1].trim()
        c.lastUsed = System.currentTimeMillis()
        idleHandler.removeCallbacks(idleClose)
        idleHandler.postDelayed(idleClose, IDLE_CLOSE_MS + 500)
        android.util.Log.i("OpenMultyXmpp",
            "timing ms: ${if (reused) "reused" else "opened"}=$tReady reply=${c.lastUsed - t0}")
        htmlUnescape(raw)
    } catch (e: Throwable) {
        // Whatever went wrong, the stream may hold half a reply: never reuse it.
        dropConn()
        throw e
    }
}

private fun htmlUnescape(s: String): String {
    val sb = StringBuilder(s.length)
    var i = 0
    while (i < s.length) {
        val c = s[i]
        if (c == '&') {
            val semi = s.indexOf(';', i)
            if (semi > i) {
                val ent = s.substring(i + 1, semi)
                val rep = when {
                    ent == "amp" -> "&"
                    ent == "lt" -> "<"
                    ent == "gt" -> ">"
                    ent == "quot" -> "\""
                    ent == "apos" -> "'"
                    ent.startsWith("#x") -> {
                        val cp = ent.substring(2).toIntOrNull(16); if (cp != null) String(Character.toChars(cp)) else null
                    }
                    ent.startsWith("#") -> {
                        val cp = ent.substring(1).toIntOrNull(); if (cp != null) String(Character.toChars(cp)) else null
                    }
                    else -> null
                }
                if (rep != null) { sb.append(rep); i = semi + 1; continue }
            }
        }
        sb.append(c); i++
    }
    return sb.toString()
}
