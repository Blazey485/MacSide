package com.macside.android

import android.content.Context
import androidx.datastore.core.DataStore
import androidx.datastore.preferences.core.Preferences
import androidx.datastore.preferences.core.booleanPreferencesKey
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.emptyPreferences
import androidx.datastore.preferences.core.longPreferencesKey
import androidx.datastore.preferences.core.stringPreferencesKey
import androidx.datastore.preferences.preferencesDataStore
import java.io.IOException
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.catch
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.map

data class MacSideConfig(
    val name: String = "",
    val baseUrl: String = "",
    val token: String = "",
    val lastPingId: Long = 0L,
    val listenerRunning: Boolean = false,
    val lastCheckStatus: String = ""
)

private val Context.dataStore: DataStore<Preferences> by preferencesDataStore(
    name = "macside_config"
)

/**
 * Persists the server profile in DataStore Preferences. The token is stored
 * only as TokenVault ciphertext (Android Keystore AES/GCM); [MacSideConfig]
 * decrypts it on read for in-memory use and it is never logged.
 */
class ConfigStore(context: Context) {

    private val appContext = context.applicationContext
    private val vault = TokenVault()

    private object Keys {
        val name = stringPreferencesKey("server_name")
        val baseUrl = stringPreferencesKey("base_url")
        val encryptedToken = stringPreferencesKey("encrypted_token")
        val lastPingId = longPreferencesKey("last_ping_id")
        val listenerRunning = booleanPreferencesKey("listener_running")
        val lastCheckStatus = stringPreferencesKey("last_check_status")
    }

    val configFlow: Flow<MacSideConfig> = appContext.dataStore.data
        .catch { cause ->
            if (cause is IOException) emit(emptyPreferences()) else throw cause
        }
        .map { prefs ->
            MacSideConfig(
                name = prefs[Keys.name].orEmpty(),
                baseUrl = prefs[Keys.baseUrl].orEmpty(),
                token = vault.decrypt(prefs[Keys.encryptedToken]),
                lastPingId = prefs[Keys.lastPingId] ?: 0L,
                listenerRunning = prefs[Keys.listenerRunning] ?: false,
                lastCheckStatus = prefs[Keys.lastCheckStatus].orEmpty()
            )
        }

    suspend fun snapshot(): MacSideConfig = configFlow.first()

    /** Saves the whole profile (used by Save & Test / Open Panel). */
    suspend fun saveProfile(name: String, baseUrl: String, token: String) {
        val encrypted = vault.encrypt(token)
        appContext.dataStore.edit { prefs ->
            prefs[Keys.name] = name
            prefs[Keys.baseUrl] = baseUrl
            prefs[Keys.encryptedToken] = encrypted
        }
    }

    /** Saves only the token (used when syncing a token changed in the panel). */
    suspend fun saveToken(token: String) {
        val encrypted = vault.encrypt(token)
        appContext.dataStore.edit { prefs ->
            prefs[Keys.encryptedToken] = encrypted
        }
    }

    suspend fun setLastPingId(id: Long) {
        appContext.dataStore.edit { prefs -> prefs[Keys.lastPingId] = id }
    }

    suspend fun setListenerState(running: Boolean, lastCheckStatus: String? = null) {
        appContext.dataStore.edit { prefs ->
            prefs[Keys.listenerRunning] = running
            if (lastCheckStatus != null) prefs[Keys.lastCheckStatus] = lastCheckStatus
        }
    }

    suspend fun setLastCheckStatus(status: String) {
        appContext.dataStore.edit { prefs -> prefs[Keys.lastCheckStatus] = status }
    }
}

object Urls {
    /**
     * Normalizes a user-entered server URL: trims whitespace, defaults the
     * scheme to http:// (the MacSide server is a plain-HTTP LAN server), and
     * removes trailing slashes so callers can append "/status" etc.
     */
    fun normalize(raw: String): String {
        var url = raw.trim()
        if (url.isEmpty()) return ""
        if (!url.startsWith("http://", ignoreCase = true) &&
            !url.startsWith("https://", ignoreCase = true)
        ) {
            url = "http://$url"
        }
        return url.trimEnd('/')
    }
}
