package com.macside.android

import java.net.HttpURLConnection
import java.net.URL
import org.junit.Assume.assumeTrue
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Live interop check against a real, already-running MacSide server.
 *
 * Skipped unless both environment variables are set (android/interop-check.sh
 * sets them and starts the server):
 *   MACSIDE_INTEROP_BASE_URL=http://127.0.0.1:47931
 *   MACSIDE_INTEROP_TOKEN=testtoken
 *
 * Mints headers with the app's own [AuthCrypto] code and asserts the real
 * server returns 200 for a correct header and 401 without one / with a
 * wrong token.
 */
class InteropLiveTest {

    private fun get(url: String, headers: Map<String, String> = emptyMap()): Pair<Int, String> {
        val connection = URL(url).openConnection() as HttpURLConnection
        try {
            connection.requestMethod = "GET"
            connection.connectTimeout = 5_000
            connection.readTimeout = 15_000
            connection.useCaches = false
            headers.forEach { (name, value) -> connection.setRequestProperty(name, value) }
            val code = connection.responseCode
            val stream = if (code in 200..299) connection.inputStream else connection.errorStream
            val body = stream?.readBytes()?.toString(Charsets.UTF_8).orEmpty()
            return code to body
        } finally {
            connection.disconnect()
        }
    }

    private fun jsonString(body: String, key: String): String? =
        Regex("\"$key\"\\s*:\\s*\"([^\"]*)\"").find(body)?.groupValues?.get(1)

    @Test
    fun liveServerAcceptsAuthCryptoHeaderAndRejectsOthers() {
        val base = System.getenv("MACSIDE_INTEROP_BASE_URL")
        val token = System.getenv("MACSIDE_INTEROP_TOKEN")
        assumeTrue(
            "Set MACSIDE_INTEROP_BASE_URL/MACSIDE_INTEROP_TOKEN (see android/interop-check.sh); skipping live interop test.",
            !base.isNullOrBlank() && !token.isNullOrBlank()
        )
        val baseUrl = base!!.trimEnd('/')

        val (cryptoCode, cryptoBody) = get("$baseUrl/crypto")
        val n = jsonString(cryptoBody, "n")
        val e = jsonString(cryptoBody, "e")
        val scheme = jsonString(cryptoBody, "scheme")
        println("GET /crypto -> HTTP $cryptoCode scheme=$scheme n=${n?.take(16)}…(${n?.length} hex chars) e=$e")
        assertEquals(200, cryptoCode)
        assertEquals(AuthCrypto.SCHEME, scheme)
        assertTrue(!n.isNullOrEmpty() && !e.isNullOrEmpty())

        val header = AuthCrypto.buildAuthHeader(token!!, n!!, e!!)
        val (okCode, okBody) = get(
            "$baseUrl/status",
            mapOf("X-MacSide-Auth" to header, "X-MacSide-Enc" to AuthCrypto.SCHEME)
        )
        val ping = Regex("\"phone_ping\"\\s*:\\s*\\{[^}]*\\}").find(okBody)?.value ?: "(no phone_ping)"
        println("GET /status with encrypted auth header -> HTTP $okCode phone_ping=$ping")
        assertEquals(200, okCode)

        val (noAuthCode, _) = get("$baseUrl/status")
        println("GET /status without auth header -> HTTP $noAuthCode (expected 401)")
        assertEquals(401, noAuthCode)

        val wrongHeader = AuthCrypto.buildAuthHeader("wrong-token", n, e)
        val (wrongCode, _) = get(
            "$baseUrl/status",
            mapOf("X-MacSide-Auth" to wrongHeader, "X-MacSide-Enc" to AuthCrypto.SCHEME)
        )
        println("GET /status with wrong token -> HTTP $wrongCode (expected 401)")
        assertEquals(401, wrongCode)

        println("INTEROP OK: AuthCrypto header accepted by real server (200); missing/wrong rejected (401).")
    }
}
