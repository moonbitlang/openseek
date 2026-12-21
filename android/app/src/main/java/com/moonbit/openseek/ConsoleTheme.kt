package com.moonbit.openseek

import android.graphics.BlurMaskFilter
import android.graphics.Paint as FrameworkPaint
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.annotation.DrawableRes
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.MenuDefaults
import androidx.compose.material3.Shapes
import androidx.compose.material3.Surface
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.runtime.remember
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.isSimple
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Outline
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.asAndroidPath
import androidx.compose.ui.graphics.drawscope.drawIntoCanvas
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.PlatformTextStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.LineHeightStyle
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

// Aligned with desktop/styles/palette-light.css and palette-dark.css.
internal object MoonBitColors {
    val OnlineGreen = Color(0xFF176B46)
    val OnlineGreenDark = Color(0xFF3FD089)
    val WarningLight = Color(0xFF9A6700)
    val WarningDark = Color(0xFFE3B341)

    val LightCanvas = Color(0xFFFFFFFF)
    val LightSurface = Color(0xFFFAFAFA)
    val LightGroupedBackground = Color(0xFFF5F5F7)
    val LightSurfaceContainer = Color(0xFFF4F4F5)
    val LightSurfaceContainerHigh = Color(0xFFECECEF)
    val LightSurfaceContainerHighest = Color(0xFFE4E4E7)
    val LightTextPrimary = Color(0xFF191919)
    val LightTextSecondary = Color(0xFF565D68)
    val LightOutline = Color(0xFFE5E5E5)
    val LightOutlineStrong = Color(0xFFD1D5DB)
    val LightDanger = Color(0xFFC0453B)
    val LightDangerSoft = Color(0xFFFCEFED)

    val DarkGroupedBackground = Color(0xFF121212)
    val DarkCanvas = Color(0xFF191919)
    val DarkSurface = Color(0xFF1F1F1F)
    val DarkCardSurface = Color(0xFF222222)
    val DarkSurfaceContainer = Color(0xFF262626)
    val DarkSurfaceContainerHigh = Color(0xFF303030)
    val DarkSurfaceContainerHighest = Color(0xFF3A3A3A)
    val DarkTextPrimary = Color(0xFFF1F1F1)
    val DarkTextSecondary = Color(0xFFA3A3A3)
    val DarkOutline = Color(0xFF303030)
    val DarkOutlineStrong = Color(0xFF454545)
    val DarkDanger = Color(0xFFFF8A80)
    val DarkDangerSoft = Color(0xFF331D1D)
}

@Immutable
internal data class ConsoleColors(
    val groupedBackground: Color,
    val cardSurface: Color,
    val composerSurface: Color,
    val composerBorder: Color,
    val composerPlaceholder: Color,
    val shadowAmbient: Color,
    val shadowSpot: Color,
    val success: Color,
    val warning: Color,
    val scrim: Color,
    val avatarBackground: Color,
    val avatarForeground: Color,
)

private val LightConsoleColors = ConsoleColors(
    groupedBackground = MoonBitColors.LightGroupedBackground,
    cardSurface = MoonBitColors.LightCanvas,
    composerSurface = MoonBitColors.LightCanvas,
    composerBorder = MoonBitColors.LightOutline,
    composerPlaceholder = Color(0xFF8E95A0),
    shadowAmbient = Color(0x16000000),
    shadowSpot = Color(0x28000000),
    success = MoonBitColors.OnlineGreen,
    warning = MoonBitColors.WarningLight,
    scrim = Color(0x52000000),
    avatarBackground = Color(0x223B6EF5),
    avatarForeground = Color(0xFF2B5CE0),
)

private val DarkConsoleColors = ConsoleColors(
    groupedBackground = MoonBitColors.DarkGroupedBackground,
    cardSurface = MoonBitColors.DarkCardSurface,
    composerSurface = Color(0xFF303030),
    composerBorder = Color(0xFF434343),
    composerPlaceholder = Color(0xFF979797),
    shadowAmbient = Color(0x45000000),
    shadowSpot = Color(0x78000000),
    success = MoonBitColors.OnlineGreenDark,
    warning = MoonBitColors.WarningDark,
    scrim = Color(0x80000000),
    avatarBackground = Color(0x336B9BFF),
    avatarForeground = Color(0xFF8AB4FF),
)

private val LocalConsoleColors = staticCompositionLocalOf { LightConsoleColors }

internal object ConsoleTheme {
    val colors: ConsoleColors
        @Composable
        @ReadOnlyComposable
        get() = LocalConsoleColors.current
}

internal object ConsoleElevation {
    val BorderedFloating = 3.dp
    val Floating = 5.dp
    val Menu = 8.dp
}

@Composable
internal fun Modifier.consoleFloatingShadow(
    shape: Shape,
    elevation: Dp = ConsoleElevation.Floating,
): Modifier {
    val colors = ConsoleTheme.colors
    val ambientArgb = colors.shadowAmbient.toArgb()
    val spotArgb = colors.shadowSpot.toArgb()
    val density = LocalDensity.current
    val contactBlur = with(density) { 2.dp.toPx().coerceAtLeast(0.5f) }
    val spreadBlur = with(density) { (elevation.toPx() * 1.4f).coerceAtLeast(1f) }
    val contactPaint = remember(contactBlur, ambientArgb) {
        FrameworkPaint(FrameworkPaint.ANTI_ALIAS_FLAG).apply {
            color = ambientArgb
            maskFilter = BlurMaskFilter(contactBlur, BlurMaskFilter.Blur.NORMAL)
        }
    }
    val spreadPaint = remember(spreadBlur, spotArgb) {
        FrameworkPaint(FrameworkPaint.ANTI_ALIAS_FLAG).apply {
            color = spotArgb
            maskFilter = BlurMaskFilter(spreadBlur, BlurMaskFilter.Blur.NORMAL)
        }
    }
    return drawBehind {
        val outline = shape.createOutline(size, layoutDirection, this)
        drawIntoCanvas { canvas ->
            val native = canvas.nativeCanvas
            fun drawLayer(paint: FrameworkPaint) {
                when (outline) {
                    is Outline.Rectangle -> native.drawRect(
                        outline.rect.left, outline.rect.top, outline.rect.right, outline.rect.bottom, paint,
                    )
                    is Outline.Rounded -> {
                        val rr = outline.roundRect
                        if (rr.isSimple) {
                            native.drawRoundRect(
                                rr.left, rr.top, rr.right, rr.bottom,
                                rr.topLeftCornerRadius.x, rr.topLeftCornerRadius.y, paint,
                            )
                        } else {
                            native.drawPath(Path().apply { addRoundRect(rr) }.asAndroidPath(), paint)
                        }
                    }
                    is Outline.Generic -> native.drawPath(outline.path.asAndroidPath(), paint)
                }
            }
            // Centered omnidirectional shadow: wide soft halo + tight contact definition.
            drawLayer(spreadPaint)
            drawLayer(contactPaint)
        }
    }
}

@Composable
internal fun ConsoleFloatingSurface(
    shape: Shape,
    modifier: Modifier = Modifier,
    color: Color = ConsoleTheme.colors.cardSurface,
    contentColor: Color = MaterialTheme.colorScheme.onSurface,
    elevation: Dp = ConsoleElevation.Floating,
    border: BorderStroke? = null,
    content: @Composable () -> Unit,
) {
    Surface(
        modifier = modifier.consoleFloatingShadow(shape, elevation),
        shape = shape,
        color = color,
        contentColor = contentColor,
        border = border,
        content = content,
    )
}

@Composable
internal fun ConsoleDropdownMenu(
    expanded: Boolean,
    onDismissRequest: () -> Unit,
    modifier: Modifier = Modifier,
    content: @Composable ColumnScope.() -> Unit,
) {
    DropdownMenu(
        expanded = expanded,
        onDismissRequest = onDismissRequest,
        modifier = modifier.widthIn(min = 200.dp),
        containerColor = MaterialTheme.colorScheme.surfaceContainerLow,
        shape = RoundedCornerShape(20.dp),
        shadowElevation = ConsoleElevation.Menu,
        content = content,
    )
}

@Composable
internal fun ConsoleMenuItem(
    text: @Composable () -> Unit,
    modifier: Modifier = Modifier,
    @DrawableRes icon: Int? = null,
    trailingIcon: (@Composable () -> Unit)? = null,
    enabled: Boolean = true,
    destructive: Boolean = false,
    onClick: () -> Unit,
) {
    DropdownMenuItem(
        modifier = modifier.padding(horizontal = 8.dp).clip(RoundedCornerShape(12.dp)),
        contentPadding = PaddingValues(horizontal = 12.dp),
        text = {
            if (icon == null) text() else Row(
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Icon(painterResource(icon), null, Modifier.size(20.dp))
                text()
            }
        },
        trailingIcon = trailingIcon,
        colors = if (destructive) MenuDefaults.itemColors(textColor = MaterialTheme.colorScheme.error)
            else MenuDefaults.itemColors(),
        enabled = enabled,
        onClick = onClick,
    )
}

@Composable
internal fun ConsoleGroupCard(
    modifier: Modifier = Modifier,
    content: @Composable () -> Unit,
) {
    Surface(
        shape = MaterialTheme.shapes.large,
        color = ConsoleTheme.colors.cardSurface,
        contentColor = MaterialTheme.colorScheme.onSurface,
        border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant),
        modifier = modifier.fillMaxWidth(),
    ) {
        Column(modifier = Modifier.fillMaxWidth()) {
            content()
        }
    }
}

private val LightColorScheme = lightColorScheme(
    primary = MoonBitColors.LightTextPrimary,
    onPrimary = Color.White,
    primaryContainer = MoonBitColors.LightSurfaceContainerHigh,
    onPrimaryContainer = MoonBitColors.LightTextPrimary,
    secondary = MoonBitColors.LightTextSecondary,
    onSecondary = Color.White,
    secondaryContainer = Color(0xFFE6E6EA),
    onSecondaryContainer = MoonBitColors.LightTextPrimary,
    background = MoonBitColors.LightCanvas,
    onBackground = MoonBitColors.LightTextPrimary,
    surface = MoonBitColors.LightCanvas,
    onSurface = MoonBitColors.LightTextPrimary,
    surfaceVariant = MoonBitColors.LightSurfaceContainer,
    onSurfaceVariant = MoonBitColors.LightTextSecondary,
    surfaceTint = Color.Transparent,
    surfaceContainerLowest = MoonBitColors.LightCanvas,
    surfaceContainerLow = MoonBitColors.LightSurface,
    surfaceContainer = MoonBitColors.LightSurfaceContainer,
    surfaceContainerHigh = MoonBitColors.LightSurfaceContainerHigh,
    surfaceContainerHighest = MoonBitColors.LightSurfaceContainerHighest,
    outline = MoonBitColors.LightOutlineStrong,
    outlineVariant = MoonBitColors.LightOutline,
    error = MoonBitColors.LightDanger,
    onError = Color.White,
    errorContainer = MoonBitColors.LightDangerSoft,
    onErrorContainer = MoonBitColors.LightDanger,
    scrim = LightConsoleColors.scrim,
)

private val DarkColorScheme = darkColorScheme(
    primary = MoonBitColors.DarkTextPrimary,
    onPrimary = MoonBitColors.DarkCanvas,
    primaryContainer = Color(0xFF333336),
    onPrimaryContainer = MoonBitColors.DarkTextPrimary,
    secondary = MoonBitColors.DarkTextSecondary,
    onSecondary = MoonBitColors.DarkCanvas,
    secondaryContainer = Color(0xFF343438),
    onSecondaryContainer = MoonBitColors.DarkTextPrimary,
    background = MoonBitColors.DarkCanvas,
    onBackground = MoonBitColors.DarkTextPrimary,
    surface = MoonBitColors.DarkCanvas,
    onSurface = MoonBitColors.DarkTextPrimary,
    surfaceVariant = MoonBitColors.DarkSurfaceContainer,
    onSurfaceVariant = MoonBitColors.DarkTextSecondary,
    surfaceTint = Color.Transparent,
    surfaceContainerLowest = MoonBitColors.DarkGroupedBackground,
    surfaceContainerLow = MoonBitColors.DarkSurface,
    surfaceContainer = MoonBitColors.DarkSurfaceContainer,
    surfaceContainerHigh = MoonBitColors.DarkSurfaceContainerHigh,
    surfaceContainerHighest = MoonBitColors.DarkSurfaceContainerHighest,
    outline = MoonBitColors.DarkOutlineStrong,
    outlineVariant = MoonBitColors.DarkOutline,
    error = MoonBitColors.DarkDanger,
    onError = Color(0xFF2A1B1B),
    errorContainer = MoonBitColors.DarkDangerSoft,
    onErrorContainer = MoonBitColors.DarkDanger,
    scrim = DarkConsoleColors.scrim,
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
    headlineMedium = DefaultTypography.headlineMedium.copy(
        fontSize = 26.sp,
        lineHeight = 32.sp,
        fontWeight = FontWeight.SemiBold,
        letterSpacing = (-0.4).sp,
    ).centered(),
    headlineSmall = DefaultTypography.headlineSmall.copy(
        fontSize = 22.sp,
        lineHeight = 28.sp,
        fontWeight = FontWeight.SemiBold,
        letterSpacing = (-0.25).sp,
    ).centered(),
    titleLarge = DefaultTypography.titleLarge.copy(
        fontSize = 20.sp,
        lineHeight = 26.sp,
        fontWeight = FontWeight.SemiBold,
        letterSpacing = (-0.2).sp,
    ).centered(),
    titleMedium = DefaultTypography.titleMedium.copy(
        fontSize = 17.sp,
        lineHeight = 22.sp,
        fontWeight = FontWeight.SemiBold,
        letterSpacing = (-0.15).sp,
    ).centered(),
    titleSmall = DefaultTypography.titleSmall.copy(
        fontSize = 15.sp,
        lineHeight = 20.sp,
        fontWeight = FontWeight.SemiBold,
        letterSpacing = 0.sp,
    ).centered(),
    bodyLarge = DefaultTypography.bodyLarge.copy(
        fontSize = 15.5.sp,
        lineHeight = 22.sp,
        fontWeight = FontWeight.Normal,
        letterSpacing = 0.sp,
    ).centered(),
    bodyMedium = DefaultTypography.bodyMedium.copy(
        fontSize = 14.sp,
        lineHeight = 20.sp,
        fontWeight = FontWeight.Normal,
        letterSpacing = 0.sp,
    ).centered(),
    bodySmall = DefaultTypography.bodySmall.copy(
        fontSize = 13.sp,
        lineHeight = 18.sp,
        fontWeight = FontWeight.Normal,
        letterSpacing = 0.sp,
    ).centered(),
    labelLarge = DefaultTypography.labelLarge.copy(
        fontSize = 14.sp,
        lineHeight = 20.sp,
        fontWeight = FontWeight.Medium,
        letterSpacing = 0.sp,
    ).centered(),
    labelMedium = DefaultTypography.labelMedium.copy(
        fontSize = 12.sp,
        lineHeight = 16.sp,
        fontWeight = FontWeight.Medium,
        letterSpacing = 0.15.sp,
    ).centered(),
    labelSmall = DefaultTypography.labelSmall.copy(
        fontSize = 11.sp,
        lineHeight = 14.sp,
        fontWeight = FontWeight.Medium,
        letterSpacing = 0.2.sp,
    ).centered(),
)

private val MoonBitShapes = Shapes(
    extraSmall = RoundedCornerShape(6.dp),
    small = RoundedCornerShape(10.dp),
    medium = RoundedCornerShape(14.dp),
    large = RoundedCornerShape(18.dp),
    extraLarge = RoundedCornerShape(24.dp),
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
    val consoleColors = if (darkTheme) DarkConsoleColors else LightConsoleColors
    CompositionLocalProvider(LocalConsoleColors provides consoleColors) {
        MaterialTheme(
            colorScheme = if (darkTheme) DarkColorScheme else LightColorScheme,
            typography = MoonBitTypography,
            shapes = MoonBitShapes,
            content = content,
        )
    }
}
