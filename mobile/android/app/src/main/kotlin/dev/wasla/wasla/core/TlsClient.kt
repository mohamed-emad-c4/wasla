package dev.wasla.wasla.core

import java.net.InetSocketAddress
import java.net.Socket
import java.security.MessageDigest
import java.security.cert.CertificateException
import java.security.cert.X509Certificate
import javax.net.ssl.*

object Fingerprint {
    fun of(der: ByteArray): String = MessageDigest.getInstance("SHA-256").digest(der).joinToString("") { "%02x".format(it) }
    fun verify(der: ByteArray, expected: String) {
        if (!MessageDigest.isEqual(of(der).toByteArray(), expected.toByteArray())) throw CertificateException("Server fingerprint mismatch")
    }
}

interface ConnectionClient {
    fun connect(address: Address, pin: String, own: (Socket) -> Unit): Socket
}

class TlsClient(private val keyManager: KeyManager) : ConnectionClient {
    // The owner receives even the unconnected socket, so cancellation closes connect/handshake too.
    override fun connect(address: Address, pin: String, own: (Socket) -> Unit): SSLSocket {
        val trust = object : X509TrustManager {
            override fun getAcceptedIssuers(): Array<X509Certificate> = emptyArray()
            override fun checkClientTrusted(chain: Array<X509Certificate>, authType: String) = throw CertificateException("Client only")
            override fun checkServerTrusted(chain: Array<X509Certificate>, authType: String) {
                if (chain.isEmpty()) throw CertificateException("Missing server certificate")
                Fingerprint.verify(chain[0].encoded, pin)
            }
        }
        val context = SSLContext.getInstance("TLSv1.3")
        context.init(arrayOf(keyManager), arrayOf(trust), null)
        val socket = context.socketFactory.createSocket() as SSLSocket
        own(socket)
        try {
            socket.enabledProtocols = arrayOf("TLSv1.3")
            socket.soTimeout = 8000
            socket.connect(InetSocketAddress(address.host, address.port), 5000)
            socket.startHandshake()
            Fingerprint.verify(socket.session.peerCertificates[0].encoded, pin)
            return socket
        } catch (e: Exception) { socket.close(); throw e }
    }
}
