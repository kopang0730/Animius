package com.lanlinju.animius.presentation.theme

import android.app.Activity
import android.os.Build
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.ColorScheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Shapes
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.dynamicDarkColorScheme
import androidx.compose.material3.dynamicLightColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.unit.dp
import androidx.core.view.WindowCompat
import com.lanlinju.animius.util.SettingsPreferences
import com.lanlinju.animius.util.getSchemeFromSeed

private val DarkColorScheme = darkColorScheme(
    primary = Purple80,
    secondary = PurpleGrey80,
    tertiary = Pink80
)

private val LightColorScheme = lightColorScheme(
    primary = Color(0xFF206952), onPrimary = Color.White,
    primaryContainer = Color(0xFFD3F2E4), onPrimaryContainer = Color(0xFF0D4B39),
    secondary = Color(0xFF50655B), onSecondary = Color.White,
    secondaryContainer = Color(0xFFDBEFE5), onSecondaryContainer = Color(0xFF194E3C),
    tertiary = Color(0xFFA45136), tertiaryContainer = Color(0xFFFFDFD0),
    background = Color(0xFFF9FAF6), onBackground = Color(0xFF192420),
    surface = Color(0xFFF9FAF6), onSurface = Color(0xFF192420),
    surfaceContainerLowest = Color.White, surfaceContainerLow = Color(0xFFF3F5F0),
    surfaceContainer = Color(0xFFEDF1EC), surfaceContainerHigh = Color(0xFFE7ECE7),
    surfaceContainerHighest = Color(0xFFE1E7E2), surfaceVariant = Color(0xFFE5ECE5),
    onSurfaceVariant = Color(0xFF53635B), outlineVariant = Color(0xFFD4DED7),
    surfaceTint = Color(0xFF206952), inversePrimary = Color(0xFF98D8BD)
)

const val DISABLED_ALPHA = .38f
const val SECONDARY_ALPHA = .78f

private val DefaultShapes = Shapes(
    extraSmall = RoundedCornerShape(4.dp),
    small = RoundedCornerShape(8.dp),
    medium = RoundedCornerShape(16.dp),
    large = RoundedCornerShape(24.dp),
    extraLarge = RoundedCornerShape(32.dp)
)

@Immutable
class Padding {
    val extraSmall = 4.dp
    val small = 8.dp
    val medium = 16.dp
    val large = 24.dp
    val extraLarge = 32.dp
}

private val DefaultPadding = Padding()

val MaterialTheme.padding: Padding get() = DefaultPadding

@Composable
fun AnimeTheme(
    darkTheme: Boolean = isSystemInDarkTheme(),
    customColorScheme: ColorScheme = LightColorScheme,
    // Dynamic color is available on Android 12+
    dynamicColor: Boolean = true,
    content: @Composable () -> Unit
) {
    val colorScheme = when {
        dynamicColor && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S -> {
            val context = LocalContext.current
            if (darkTheme) dynamicDarkColorScheme(context) else dynamicLightColorScheme(context)
        }

        else -> customColorScheme
    }

    val view = LocalView.current
    if (!view.isInEditMode) {
        SideEffect {
            val activity = view.context as Activity
            val insetsController = WindowCompat.getInsetsController(activity.window, view)
            insetsController.isAppearanceLightStatusBars = !darkTheme
            insetsController.isAppearanceLightNavigationBars = !darkTheme
        }
    }

    MaterialTheme(
        colorScheme = colorScheme,
        typography = Typography,
        shapes = DefaultShapes,
        content = content
    )
}

@Composable
fun AnimeTheme(content: @Composable () -> Unit) {
    val themeModeState by SettingsPreferences.themeMode.collectAsState()
    val customColor by SettingsPreferences.customColor.collectAsState()
    val dynamicColor by SettingsPreferences.dynamicColor.collectAsState()

    val darkTheme = when (themeModeState) {
        SettingsPreferences.ThemeMode.SYSTEM -> isSystemInDarkTheme()
        SettingsPreferences.ThemeMode.DARK -> true
        else -> false
    }

    AnimeTheme(
        darkTheme = darkTheme,
        customColorScheme = if (!darkTheme && customColor == 0xFF27705E.toInt()) LightColorScheme
            else getSchemeFromSeed(customColor, darkTheme),
        dynamicColor = dynamicColor,
        content = content
    )
}
