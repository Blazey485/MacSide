package com.macside.android

import java.security.KeyPairGenerator
import java.security.interfaces.RSAPrivateKey
import java.security.interfaces.RSAPublicKey
import java.security.spec.MGF1ParameterSpec
import java.util.Base64
import javax.crypto.Cipher
import javax.crypto.spec.OAEPParameterSpec
import javax.crypto.spec.PSource
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * JVM unit test for the MacSide auth header: builds a header with the app's
 * Kotlin code against a fresh 2048-bit RSA public key, then decrypts it with
 * the private half (OAEP SHA-256 / MGF1-SHA-256) exactly as the Mac server
 * does, and asserts the payload shape "token\n<unix>\n<32 hex>".
 */
class AuthCryptoTest {

    @Test
    fun authHeaderDecryptsToTokenTimestampNonce() {
        val keyPair = KeyPairGenerator.getInstance("RSA").apply {
            initialize(2048)
        }.generateKeyPair()
        val publicKey = keyPair.public as RSAPublicKey
        val privateKey = keyPair.private as RSAPrivateKey

        // Go through the hex n/e path the app uses with GET /crypto.
        val nHex = publicKey.modulus.toString(16)
        val eHex = publicKey.publicExponent.toString(16)
        val token = "testtoken"

        val header = AuthCrypto.buildAuthHeader(token, nHex, eHex)

        val ciphertext = Base64.getDecoder().decode(header)
        assertEquals("2048-bit RSA ciphertext must be 256 bytes", 256, ciphertext.size)

        val decipher = Cipher.getInstance("RSA/ECB/OAEPWithSHA-256AndMGF1Padding")
        decipher.init(
            Cipher.DECRYPT_MODE,
            privateKey,
            OAEPParameterSpec(
                "SHA-256",
                "MGF1",
                MGF1ParameterSpec.SHA256,
                PSource.PSpecified.DEFAULT
            )
        )
        val payload = String(decipher.doFinal(ciphertext), Charsets.UTF_8)

        val parts = payload.split("\n")
        assertEquals(3, parts.size)
        assertEquals(token, parts[0])

        val timestamp = parts[1].toLong()
        val now = System.currentTimeMillis() / 1000L
        assertTrue(
            "timestamp $timestamp should be recent (now=$now)",
            kotlin.math.abs(now - timestamp) <= 10L
        )

        val nonce = parts[2]
        assertEquals("nonce must be 32 chars", 32, nonce.length)
        assertTrue("nonce must be lowercase hex: $nonce", nonce.all { it in '0'..'9' || it in 'a'..'f' })
    }

    @Test
    fun nonceIs32LowercaseHexChars() {
        repeat(100) {
            val nonce = AuthCrypto.randomNonceHex()
            assertEquals(32, nonce.length)
            assertTrue(nonce.all { it in '0'..'9' || it in 'a'..'f' })
        }
    }

    @Test
    fun payloadFormatIsTokenNewlineUnixNewlineNonce() {
        assertEquals(
            "tok\n1700000000\n0123456789abcdef0123456789abcdef",
            AuthCrypto.payload("tok", 1_700_000_000L, "0123456789abcdef0123456789abcdef")
        )
    }
}
