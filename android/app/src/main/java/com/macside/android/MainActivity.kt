package com.macside.android

import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.MaterialTheme
import androidx.compose.ui.unit.dp
import com.macside.android.ui.theme.MacSideTheme
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

// POST_NOTIFICATIONS is API 33+; use the literal so this also loads on older
// Android versions where the Manifest constant does not exist.
private const val POST_NOTIFICATIONS_PERMISSION = "android.permission.POST_NOTIFICATIONS"

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContent {
            MacSideTheme {
                ConfigScreen()
            }
        }
    }
}

/** Returned outcome of the Save & Test probe, shown distinctly in the UI. */
private sealed class TestOutcome {
    data class Ok(val url: String) : TestOutcome()
    object Unauthorized : TestOutcome()
    data class Unreachable(val detail: String) : TestOutcome()
    data class HttpError(val code: Int, val detail: String) : TestOutcome()
    data class InvalidInput(val detail: String) : TestOutcome()
}

@Composable
private fun ConfigScreen() {
    val context = LocalContext.current
    val store = remember { ConfigStore(context.applicationContext) }
    val scope = rememberCoroutineScope()

    var serverName by remember { mutableStateOf("") }
    var baseUrl by remember { mutableStateOf("") }
    var token by remember { mutableStateOf("") }
    var showToken by remember { mutableStateOf(false) }
    var fieldsLoaded by remember { mutableStateOf(false) }

    var testing by remember { mutableStateOf(false) }
    var testOutcome by remember { mutableStateOf<TestOutcome?>(null) }

    val config by store.configFlow.collectAsState(initial = MacSideConfig())

    LaunchedEffect(Unit) {
        if (!fieldsLoaded) {
            val saved = store.snapshot()
            serverName = saved.name
            baseUrl = saved.baseUrl
            token = saved.token
            fieldsLoaded = true
        }
    }

    fun persistFields(): String {
        val normalizedUrl = Urls.normalize(baseUrl)
        baseUrl = normalizedUrl
        return normalizedUrl
    }

    fun startListenerService() {
        scope.launch {
            persistFields()
            store.saveProfile(serverName.trim(), baseUrl, token.trim())
            store.setListenerState(true, "Starting listener…")
            try {
                PingListenerService.start(context)
            } catch (e: Exception) {
                store.setListenerState(false, "Listener could not start: ${e.javaClass.simpleName}")
                Toast.makeText(
                    context,
                    "Could not start the ping listener. Open the app and try again while it is in the foreground.",
                    Toast.LENGTH_LONG
                ).show()
            }
        }
    }

    fun stopListenerService() {
        scope.launch {
            PingListenerService.stop(context)
            store.setListenerState(false, "Listener stopped.")
        }
    }

    // This launcher is only ever used to enable the ping listener, so its
    // callback starts the listener unconditionally. (A remember'd pending
    // flag would be lost if the activity were recreated while the system
    // permission dialog is showing, silently dropping the start.)
    val notificationPermissionLauncher =
        rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
            startListenerService()
            if (!granted) {
                testOutcome = TestOutcome.InvalidInput(
                    "Notifications permission was not granted — the listener " +
                        "starts, but ping alerts may be silent until you allow " +
                        "notifications for MacSide in Android Settings."
                )
            }
        }

    fun onListenerToggled(wanted: Boolean) {
        if (!wanted) {
            stopListenerService()
            return
        }
        val normalized = Urls.normalize(baseUrl)
        if (normalized.isBlank() || token.trim().isEmpty()) {
            testOutcome = TestOutcome.InvalidInput(
                "Enter the server URL and token, then Save & Test before starting the listener."
            )
            return
        }
        testOutcome = null
        val needsPermission = Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            context.checkSelfPermission(POST_NOTIFICATIONS_PERMISSION) !=
            PackageManager.PERMISSION_GRANTED
        if (needsPermission) {
            notificationPermissionLauncher.launch(POST_NOTIFICATIONS_PERMISSION)
        } else {
            startListenerService()
        }
    }

    fun onSaveAndTest() {
        val normalized = persistFields()
        val trimmedToken = token.trim()
        if (normalized.isBlank()) {
            testOutcome = TestOutcome.InvalidInput("Enter the server URL, e.g. http://192.168.1.20:47829")
            return
        }
        if (trimmedToken.isEmpty()) {
            testOutcome = TestOutcome.InvalidInput("Enter the token printed on your Mac.")
            return
        }
        testing = true
        testOutcome = null
        scope.launch {
            store.saveProfile(serverName.trim(), normalized, trimmedToken)
            val result = withContext(Dispatchers.IO) {
                MacSideClient().fetchStatus(normalized, trimmedToken)
            }
            testing = false
            testOutcome = when (result) {
                is MacSideClient.StatusResult.Ok ->
                    TestOutcome.Ok(normalized)
                is MacSideClient.StatusResult.Unauthorized ->
                    TestOutcome.Unauthorized
                is MacSideClient.StatusResult.Unreachable ->
                    TestOutcome.Unreachable(result.message)
                is MacSideClient.StatusResult.HttpError ->
                    TestOutcome.HttpError(result.code, result.message)
            }
        }
    }

    fun onOpenPanel() {
        val normalized = persistFields()
        if (normalized.isBlank()) {
            testOutcome = TestOutcome.InvalidInput("Enter the server URL first, e.g. http://192.168.1.20:47829")
            return
        }
        scope.launch {
            store.saveProfile(serverName.trim(), normalized, token.trim())
            context.startActivity(Intent(context, PanelActivity::class.java))
        }
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .verticalScroll(rememberScrollState())
            .padding(20.dp)
    ) {
        Text(
            text = "MacSide",
            style = MaterialTheme.typography.headlineMedium,
            color = MaterialTheme.colorScheme.primary
        )
        Spacer(Modifier.height(4.dp))
        Text(
            text = "Android companion for your Mac — same LAN only, no account, no cloud.",
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant
        )
        Spacer(Modifier.height(20.dp))

        OutlinedTextField(
            value = serverName,
            onValueChange = { serverName = it },
            label = { Text("Server name") },
            placeholder = { Text("My Mac") },
            singleLine = true,
            modifier = Modifier.fillMaxWidth()
        )
        Spacer(Modifier.height(12.dp))
        OutlinedTextField(
            value = baseUrl,
            onValueChange = { baseUrl = it },
            label = { Text("Server URL") },
            placeholder = { Text("http://192.168.x.x:47829") },
            singleLine = true,
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri),
            modifier = Modifier.fillMaxWidth()
        )
        Spacer(Modifier.height(12.dp))
        OutlinedTextField(
            value = token,
            onValueChange = { token = it },
            label = { Text("Token") },
            placeholder = { Text("Token printed on your Mac") },
            singleLine = true,
            visualTransformation = if (showToken) {
                VisualTransformation.None
            } else {
                PasswordVisualTransformation()
            },
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password),
            trailingIcon = {
                TextButton(onClick = { showToken = !showToken }) {
                    Text(if (showToken) "Hide" else "Show")
                }
            },
            modifier = Modifier.fillMaxWidth()
        )

        Spacer(Modifier.height(16.dp))
        Button(
            onClick = ::onSaveAndTest,
            enabled = !testing,
            modifier = Modifier.fillMaxWidth()
        ) {
            Text(if (testing) "Testing…" else "Save & Test")
        }
        Spacer(Modifier.height(10.dp))
        OutlinedButton(
            onClick = ::onOpenPanel,
            modifier = Modifier.fillMaxWidth()
        ) {
            Text("Open Panel")
        }

        testOutcome?.let { outcome ->
            Spacer(Modifier.height(12.dp))
            val (message, isError) = when (outcome) {
                is TestOutcome.Ok -> "OK — connected to ${outcome.url}." to false
                TestOutcome.Unauthorized ->
                    "401 — sign-in rejected. Check the token; the Mac must trust this device/token." to true
                is TestOutcome.Unreachable ->
                    "Unreachable — cannot reach the Mac (${outcome.detail}). Check Wi-Fi, the LAN address, and that MacSide is running on the Mac." to true
                is TestOutcome.HttpError ->
                    "The server returned HTTP ${outcome.code} (${outcome.detail})." to true
                is TestOutcome.InvalidInput -> outcome.detail to true
            }
            Text(
                text = message,
                style = MaterialTheme.typography.bodyMedium,
                color = if (isError) {
                    MaterialTheme.colorScheme.error
                } else {
                    MaterialTheme.colorScheme.primary
                }
            )
        }

        Spacer(Modifier.height(24.dp))
        Card(
            colors = CardDefaults.cardColors(
                containerColor = MaterialTheme.colorScheme.surfaceVariant
            ),
            modifier = Modifier.fillMaxWidth()
        ) {
            Column(Modifier.padding(16.dp)) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    modifier = Modifier.fillMaxWidth()
                ) {
                    Column(Modifier.weight(1f)) {
                        Text(
                            text = "Ping listener",
                            style = MaterialTheme.typography.titleMedium,
                            color = MaterialTheme.colorScheme.onSurface
                        )
                        Text(
                            text = "Vibrates and notifies when your Mac pings this phone, even with the app closed.",
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                    }
                    Switch(
                        checked = config.listenerRunning,
                        onCheckedChange = ::onListenerToggled
                    )
                }
                Spacer(Modifier.height(8.dp))
                Text(
                    text = config.lastCheckStatus.ifBlank {
                        "Listener off — last check: not checked yet."
                    },
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
                Spacer(Modifier.height(4.dp))
                Text(
                    text = "Tip: set MacSide battery use to Unrestricted in Android Settings so pings are not delayed.",
                    style = MaterialTheme.typography.bodySmall,
                    color = Color(0xFF9FB0C3)
                )
            }
        }

        Spacer(Modifier.height(20.dp))
        Text(
            text = "Your token is stored encrypted on this device (Android Keystore) and is only ever sent to your Mac, encrypted per request. Nothing leaves your LAN.",
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant
        )
    }
}
