package com.macside.android.ui.theme

import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color

// Panel "standard" theme: background #090d12, accent #6ee7b7.
val PanelBackground = Color(0xFF090D12)
val PanelAccent = Color(0xFF6EE7B7)
private val PanelOnBackground = Color(0xFFE6EDF3)
private val PanelError = Color(0xFFFCA5A5)

private val DarkScheme = darkColorScheme(
    primary = PanelAccent,
    onPrimary = PanelBackground,
    background = PanelBackground,
    onBackground = PanelOnBackground,
    surface = PanelBackground,
    onSurface = PanelOnBackground,
    surfaceVariant = Color(0xFF141D27),
    onSurfaceVariant = Color(0xFF9FB0C3),
    error = PanelError,
    onError = PanelBackground
)

@Composable
fun MacSideTheme(content: @Composable () -> Unit) {
    MaterialTheme(colorScheme = DarkScheme, content = content)
}
