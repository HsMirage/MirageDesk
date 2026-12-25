package com.miragedesk.app.ui.theme

import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color

// Unified MirageDesk paper & ink monochrome palette (mirrors harmonyos AppTheme.ets).
object MirageColors {
    val BgCanvas = Color(0xFFF6F6F4)
    val BgCard = Color(0xFFFFFFFF)
    val BgSubtle = Color(0xFFF2F2EF)
    val BgInput = Color(0xFFF0F0EC)
    val Border = Color(0xFFE4E4E0)
    val Divider = Color(0xFFECECE7)

    val TextPrimary = Color(0xFF161616)
    val TextSecondary = Color(0xFF5C5C57)
    val TextMuted = Color(0xFF8E8E87)

    val Brand = Color(0xFF181818)
    val BrandSoft = Color(0xFFEBEBE7)
    val Success = Color(0xFF12B76A)
    val SuccessSoft = Color(0xFFECFDF3)
    val Warning = Color(0xFFF59E0B)
    val WarningSoft = Color(0xFFFEF7E6)
    val Danger = Color(0xFFF04438)
    val DangerSoft = Color(0xFFFEF3F2)

    // Immersive dark session shell (Remote / Terminal)
    val DarkBg = Color(0xFF0F0F0F)
    val DarkSurface = Color(0xFF171716)
    val DarkSheet = Color(0xF5161615)
    val DarkPill = Color(0xD6121211)
    val DarkCard = Color(0x14FFFFFF)
    val DarkCardActive = Color(0x38F4F4F2)
    val DarkBorder = Color(0x1FFFFFFF)
    val DarkText = Color(0xFFF4F4F2)
    val DarkSubtext = Color(0xFFA1A19A)
    val DarkDangerSoft = Color(0x2EF04438)
    val DarkDangerText = Color(0xFFFF7A7A)
    val DarkSuccessText = Color(0xFF34D399)
}

fun sourceBadgeLabel(source: String, host: String = ""): Pair<String, Color> {
    val norm = source.lowercase()
    return when {
        norm == "lan" -> "内网" to Color(0xFF2563EB)
        norm == "tailscale" || host.startsWith("100.") -> "组网" to Color(0xFF0D9488)
        norm == "custom" -> "自建" to Color(0xFF7C3AED)
        norm == "official" -> "官方" to Color(0xFF475569)
        norm == "public" -> "公网" to Color(0xFFD97706)
        host.startsWith("192.168.") || host.startsWith("10.") || host.startsWith("172.") ->
            "内网" to Color(0xFF2563EB)
        else -> "" to MirageColors.TextMuted
    }
}

fun protoLabel(proto: String): String = when (proto.lowercase()) {
    "rustdesk" -> "RustDesk"
    "rdp" -> "RDP"
    "vnc" -> "VNC"
    "ssh" -> "SSH"
    "moonlight" -> "Moonlight"
    else -> proto.uppercase()
}

private val LightColors = lightColorScheme(
    primary = MirageColors.Brand,
    onPrimary = Color.White,
    secondary = MirageColors.TextSecondary,
    onSecondary = Color.White,
    background = MirageColors.BgCanvas,
    onBackground = MirageColors.TextPrimary,
    surface = MirageColors.BgCard,
    onSurface = MirageColors.TextPrimary,
    surfaceVariant = MirageColors.BgSubtle,
    onSurfaceVariant = MirageColors.TextSecondary,
    outline = MirageColors.Border,
    error = MirageColors.Danger,
    onError = Color.White,
)

@Composable
fun MirageDeskTheme(content: @Composable () -> Unit) {
    MaterialTheme(
        colorScheme = LightColors,
        content = content,
    )
}
