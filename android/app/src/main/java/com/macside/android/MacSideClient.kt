package com.macside.android

import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.security.PublicKey
import org.json.JSONObject

/**
 * Minimal MacSide LAN client on HttpURLConnection (no networking libraries).
 *
 * GET /status with the encrypted auth header from [AuthCrypto], mirroring
 * panel.js `api()`:
 *  - the /crypto public key is fetched once and cached;
 *  - on a 401 that carries fresh crypto, retry exactly once with it
 *    (the server restarted with a new key).
 */
class MacSideClient {

    sealed class StatusResult {
        data class Ok(
            val pingId: Long,
            val pingActive: Boolean,
            val pingMessage: String,
            val body: String
        ) : StatusResult()

        data class Unauthorized(val message: String) : StatusResult()
        data class Unreachable(val message: String) : StatusResult()
        data class HttpError(val code: Int, val message: String) : StatusResult()
    }

    @Volatile
    private var cachedPublicKey: PublicKey? = null

    fun invalidateCryptoCache() {
        cachedPublicKey = null
    }

    fun fetchStatus(baseUrl: String, token: String): StatusResult {
        val base = baseUrl.trimEnd('/')
        return try {
            val publicKey = cachedPublicKey ?: fetchCrypto(base)
            val first = getStatusOnce(base, token, publicKey)
            if (first.code == 401) {
                val fresh = parseCrypto(first.body)
                if (fresh != null) {
                    cachedPublicKey = fresh
                    val retry = getStatusOnce(base, token, fresh)
                    return when (retry.code) {
                        200 -> okResult(retry.body)
                        401 -> StatusResult.Unauthorized(messageOf(retry.body, retry.code))
                        else -> if (retry.code in 200..299) {
                            okResult(retry.body)
                        } else {
                            StatusResult.HttpError(retry.code, messageOf(retry.body, retry.code))
                        }
                    }
                }
                return StatusResult.Unauthorized(messageOf(first.body, first.code))
            }
            when {
                first.code in 200..299 -> okResult(first.body)
                else -> StatusResult.HttpError(first.code, messageOf(first.body, first.code))
            }
        } catch (e: IOException) {
            StatusResult.Unreachable(e.message ?: e.javaClass.simpleName)
        } catch (e: Exception) {
            StatusResult.Unreachable(e.message ?: e.javaClass.simpleName)
        }
    }

    private fun getStatusOnce(base: String, token: String, publicKey: PublicKey): RawResponse {
        val headers = AuthCrypto.authHeaders(token, publicKey)
        return rawGet("$base/status", headers)
    }

    /** GET /crypto (unauthenticated, like the panel) and cache the key. */
    private fun fetchCrypto(base: String): PublicKey {
        val response = rawGet("$base/crypto", emptyMap())
        if (response.code !in 200..299) {
            throw IOException("GET /crypto returned HTTP ${response.code}")
        }
        val key = parseCrypto(response.body)
            ?: throw IOException("GET /crypto returned no usable crypto key")
        cachedPublicKey = key
        return key
    }

    private fun parseCrypto(body: String): PublicKey? {
        return try {
            val crypto = JSONObject(body).optJSONObject("crypto") ?: return null
            val n = crypto.optString("n")
            val e = crypto.optString("e")
            val scheme = crypto.optString("scheme")
            if (n.isEmpty() || e.isEmpty() || scheme != AuthCrypto.SCHEME) {
                null
            } else {
                AuthCrypto.publicKeyFromHex(n, e)
            }
        } catch (e: Exception) {
            null
        }
    }

    private fun okResult(body: String): StatusResult {
        val ping = try {
            JSONObject(body).optJSONObject("phone_ping")
        } catch (e: Exception) {
            null
        }
        return StatusResult.Ok(
            pingId = ping?.optLong("id", 0L) ?: 0L,
            pingActive = ping?.optBoolean("active", false) ?: false,
            pingMessage = ping?.optString("message").orEmpty(),
            body = body
        )
    }

    private fun messageOf(body: String, code: Int): String {
        return try {
            JSONObject(body).optString("message")
                .ifBlank { "HTTP $code" }
        } catch (e: Exception) {
            "HTTP $code"
        }
    }

    private data class RawResponse(val code: Int, val body: String)

    private fun rawGet(url: String, headers: Map<String, String>): RawResponse {
        val connection = URL(url).openConnection() as HttpURLConnection
        try {
            connection.requestMethod = "GET"
            connection.connectTimeout = CONNECT_TIMEOUT_MS
            connection.readTimeout = READ_TIMEOUT_MS
            connection.useCaches = false
            headers.forEach { (name, value) -> connection.setRequestProperty(name, value) }
            val code = connection.responseCode
            val stream = if (code in 200..299) {
                connection.inputStream
            } else {
                connection.errorStream
            }
            val body = stream?.readBytes()?.toString(Charsets.UTF_8).orEmpty()
            return RawResponse(code, body)
        } finally {
            connection.disconnect()
        }
    }

    private companion object {
        const val CONNECT_TIMEOUT_MS = 5_000
        const val READ_TIMEOUT_MS = 10_000
    }
}
