package local.guzq.claudepanel

import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Shapes
import androidx.compose.material3.darkColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp

private val DarkColors = darkColorScheme(
    primary = Color(0xFF7C74FF),
    onPrimary = Color.White,
    primaryContainer = Color(0xFF2B2754),
    onPrimaryContainer = Color(0xFFE5E2FF),
    secondary = Color(0xFFB3A9FF),
    onSecondary = Color(0xFF211C4A),
    background = Color(0xFF0B0E14),
    onBackground = Color(0xFFE6E8EF),
    surface = Color(0xFF11151F),
    onSurface = Color(0xFFE6E8EF),
    surfaceVariant = Color(0xFF1A1F2B),
    onSurfaceVariant = Color(0xFFA9AFBD),
    outline = Color(0xFF2C3342),
    outlineVariant = Color(0xFF202634),
    error = Color(0xFFFF6B81),
    onError = Color.White
)

private val AppShapes = Shapes(
    extraSmall = RoundedCornerShape(6.dp),
    small = RoundedCornerShape(8.dp),
    medium = RoundedCornerShape(12.dp),
    large = RoundedCornerShape(16.dp),
    extraLarge = RoundedCornerShape(22.dp)
)

@Composable
fun ClaudePanelTheme(content: @Composable () -> Unit) {
    MaterialTheme(
        colorScheme = DarkColors,
        shapes = AppShapes,
        content = content
    )
}
