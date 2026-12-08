package com.moonbit.openseek

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.PlatformTextStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.style.LineHeightStyle

// Aligned with desktop/styles/palette-light.css and palette-dark.css.
internal object MoonBitColors {
    val Accent = Color(0xFF315FE5)
    val OnlineGreen = Color(0xFF176B46)
    val OnlineGreenDark = Color(0xFF3FD089)
    val WarningAmber = Color(0xFFD97706)

    val LightCanvas = Color(0xFFFFFFFF)
    val LightSurface = Color(0xFFFAFAFA)
    val LightSurfaceContainer = Color(0xFFF2F2F2)
    val LightSurfaceContainerHigh = Color(0xFFEBEBEB)
    val LightGroupedBackground = Color(0xFFF4F4F6)
    val LightTextPrimary = Color(0xFF191919)
    val LightTextSecondary = Color(0xFF565D68)
    val LightOutline = Color(0xFFE5E5E5)
    val LightDanger = Color(0xFFC0453B)

    val DarkCanvas = Color(0xFF191919)
    val DarkSurface = Color(0xFF1F1F1F)
    val DarkSurfaceContainer = Color(0xFF252525)
    val DarkSurfaceContainerHigh = Color(0xFF2E2E2E)
    val DarkGroupedBackground = Color(0xFF141414)
    val DarkTextPrimary = Color(0xFFF1F1F1)
    val DarkTextSecondary = Color(0xFFA3A3A3)
    val DarkOutline = Color(0xFF303030)
    val DarkDanger = Color(0xFFFF8A80)
}

private val LightColorScheme = lightColorScheme(
    primary = MoonBitColors.Accent,
    onPrimary = Color.White,
    primaryContainer = Color(0xFFEEF2FE),
    onPrimaryContainer = Color(0xFF1C3AA9),
    secondary = Color(0xFF3F444D),
    onSecondary = Color.White,
    secondaryContainer = MoonBitColors.LightSurfaceContainer,
    onSecondaryContainer = MoonBitColors.LightTextPrimary,
    background = MoonBitColors.LightCanvas,
    onBackground = MoonBitColors.LightTextPrimary,
    surface = MoonBitColors.LightCanvas,
    onSurface = MoonBitColors.LightTextPrimary,
    surfaceVariant = MoonBitColors.LightSurfaceContainer,
    onSurfaceVariant = MoonBitColors.LightTextSecondary,
    surfaceContainerLowest = MoonBitColors.LightCanvas,
    surfaceContainerLow = MoonBitColors.LightSurface,
    surfaceContainer = MoonBitColors.LightSurfaceContainer,
    surfaceContainerHigh = MoonBitColors.LightSurfaceContainerHigh,
    surfaceContainerHighest = Color(0xFFE4E4E7),
    outline = Color(0xFFD4D4D8),
    outlineVariant = MoonBitColors.LightOutline,
    error = MoonBitColors.LightDanger,
    onError = Color.White,
)

private val DarkColorScheme = darkColorScheme(
    primary = MoonBitColors.Accent,
    onPrimary = Color.White,
    primaryContainer = Color(0xFF1E2740),
    onPrimaryContainer = Color(0xFFD6E0FD),
    secondary = Color(0xFFA3A3A3),
    onSecondary = Color(0xFF191919),
    secondaryContainer = MoonBitColors.DarkSurfaceContainerHigh,
    onSecondaryContainer = MoonBitColors.DarkTextPrimary,
    background = MoonBitColors.DarkCanvas,
    onBackground = MoonBitColors.DarkTextPrimary,
    surface = MoonBitColors.DarkCanvas,
    onSurface = MoonBitColors.DarkTextPrimary,
    surfaceVariant = MoonBitColors.DarkSurfaceContainer,
    onSurfaceVariant = MoonBitColors.DarkTextSecondary,
    surfaceContainerLowest = Color(0xFF121212),
    surfaceContainerLow = MoonBitColors.DarkSurface,
    surfaceContainer = MoonBitColors.DarkSurfaceContainer,
    surfaceContainerHigh = MoonBitColors.DarkSurfaceContainerHigh,
    surfaceContainerHighest = Color(0xFF363636),
    outline = Color(0xFF444444),
    outlineVariant = MoonBitColors.DarkOutline,
    error = MoonBitColors.DarkDanger,
    onError = Color(0xFF2A1B1B),
)

private val CenteredPlatformStyle = PlatformTextStyle(includeFontPadding = false)
private val CenteredLineHeightStyle = LineHeightStyle(
    alignment = LineHeightStyle.Alignment.Center,
    trim = LineHeightStyle.Trim.None,
)

private fun TextStyle.centered(): TextStyle = copy(
    platformStyle = CenteredPlatformStyle,
    lineHeightStyle = CenteredLineHeightStyle,
)

private val DefaultTypography = Typography()
private val MoonBitTypography = Typography(
    displayLarge = DefaultTypography.displayLarge.centered(),
    displayMedium = DefaultTypography.displayMedium.centered(),
    displaySmall = DefaultTypography.displaySmall.centered(),
    headlineLarge = DefaultTypography.headlineLarge.centered(),
    headlineMedium = DefaultTypography.headlineMedium.centered(),
    headlineSmall = DefaultTypography.headlineSmall.centered(),
    titleLarge = DefaultTypography.titleLarge.centered(),
    titleMedium = DefaultTypography.titleMedium.centered(),
    titleSmall = DefaultTypography.titleSmall.centered(),
    bodyLarge = DefaultTypography.bodyLarge.centered(),
    bodyMedium = DefaultTypography.bodyMedium.centered(),
    bodySmall = DefaultTypography.bodySmall.centered(),
    labelLarge = DefaultTypography.labelLarge.centered(),
    labelMedium = DefaultTypography.labelMedium.centered(),
    labelSmall = DefaultTypography.labelSmall.centered(),
)

@Composable
internal fun isConsoleDarkTheme(themeOverride: String): Boolean = when (themeOverride) {
    "dark" -> true
    "light" -> false
    else -> isSystemInDarkTheme()
}

@Composable
internal fun MoonBitTheme(
    darkTheme: Boolean = isSystemInDarkTheme(),
    content: @Composable () -> Unit,
) {
    MaterialTheme(
        colorScheme = if (darkTheme) DarkColorScheme else LightColorScheme,
        typography = MoonBitTypography,
        content = content,
    )
}
