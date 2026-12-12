package com.macside.android

import java.math.BigInteger
import java.security.KeyFactory
import java.security.PublicKey
import java.security.SecureRandom
import java.security.spec.MGF1ParameterSpec
import java.security.spec.RSAPublicKeySpec
import java.util.Base64
import javax.crypto.Cipher
import javax.crypto.spec.OAEPParameterSpec
import javax.crypto.spec.PSource

/**
 * Implements the MacSide encrypted auth header exactly as the browser panel
 * does in `authHeaders()` / `encryptSecret()` (phone/panel.js):
 *
 *   payload = "TOKEN\nUNIX_SECONDS\nNONCE"   (NONCE = 32 lowercase hex chars
 *                                             from 16 random bytes)
 *   header  = base64(RSA-OAEP-SHA256/MGF1-SHA256 encrypt(payload))
 *
 * sent as `X-MacSide-Auth` with `X-MacSide-Enc: rsa-oaep-sha256`, using the
 * public key (hex modulus/exponent) from `GET /crypto`.
 *
 * This file is intentionally pure JVM (no Android imports) so the JVM unit
 * test and the interop check against the real server reuse the same code
 * that ships in the app.
 */
object AuthCrypto {

    const val SCHEME = "rsa-oaep-sha256"

    /** The header pair sent on every authenticated request. */
    fun authHeaders(token: String, publicKey: PublicKey): Map<String, String> = mapOf(
        "X-MacSide-Auth" to buildAuthHeader(token, publicKey),
        "X-MacSide-Enc" to SCHEME
    )

    fun buildAuthHeader(
        token: String,
        publicKey: PublicKey,
        unixSeconds: Long = System.currentTimeMillis() / 1000L,
        nonceHex: String = randomNonceHex()
    ): String {
        val payload = payload(token, unixSeconds, nonceHex)
        val cipher = Cipher.getInstance("RSA/ECB/OAEPWithSHA-256AndMGF1Padding")
        cipher.init(
            Cipher.ENCRYPT_MODE,
            publicKey,
            OAEPParameterSpec(
                "SHA-256",
                "MGF1",
                MGF1ParameterSpec.SHA256,
                PSource.PSpecified.DEFAULT
            )
        )
        val encrypted = cipher.doFinal(payload.toByteArray(Charsets.UTF_8))
        return Base64.getEncoder().encodeToString(encrypted)
    }

    fun buildAuthHeader(
        token: String,
        nHex: String,
        eHex: String,
        unixSeconds: Long = System.currentTimeMillis() / 1000L,
        nonceHex: String = randomNonceHex()
    ): String = buildAuthHeader(token, publicKeyFromHex(nHex, eHex), unixSeconds, nonceHex)

    fun payload(token: String, unixSeconds: Long, nonceHex: String): String =
        "$token\n$unixSeconds\n$nonceHex"

    /** 16 random bytes rendered as 32 lowercase hex characters. */
    fun randomNonceHex(random: SecureRandom = SecureRandom()): String {
        val bytes = ByteArray(16)
        random.nextBytes(bytes)
        return bytes.joinToString("") { "%02x".format(it.toInt() and 0xFF) }
    }

    fun publicKeyFromHex(nHex: String, eHex: String): PublicKey {
        val modulus = BigInteger(nHex.trim(), 16)
        val exponent = BigInteger(eHex.trim(), 16)
        return KeyFactory.getInstance("RSA")
            .generatePublic(RSAPublicKeySpec(modulus, exponent))
    }
}
