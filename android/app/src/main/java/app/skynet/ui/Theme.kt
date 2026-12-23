package app.skynet.ui

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.input.TextFieldLineLimits
import androidx.compose.foundation.text.input.TextFieldState
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.skynet.core.LatencyStatus
import app.skynet.core.ProxyProtocol
import app.skynet.core.RulePolicy

val CanvasColor = Color(0xFFF2F2F7)
val CardColor = Color.White
val Hairline = Color.Black.copy(alpha = 0.08f)
val Accent = Color(0xFF1D6FEA)

@Composable
fun SkynetTheme(content: @Composable () -> Unit) {
    MaterialTheme(
        colorScheme = lightColorScheme(primary = Accent, background = CanvasColor, surface = CardColor),
        content = content
    )
}

@Composable
fun SkynetBrandIcon(size: Dp = 28.dp) {
    Box(
        modifier = Modifier
            .size(size)
            .clip(RoundedCornerShape(size * 0.24f))
            .background(
                Brush.linearGradient(
                    listOf(Color(0xFF0E2557), Color(0xFF1D5CC4), Color(0xFF47ADF5))
                )
            )
            .border(0.5.dp, Color.White.copy(alpha = 0.18f), RoundedCornerShape(size * 0.24f))
    ) {
        Canvas(Modifier.size(size)) {
            val w = this.size.width
            val h = this.size.height
            val top = Offset(w * 0.64f, h * 0.28f)
            val left = Offset(w * 0.25f, h * 0.48f)
            val mid = Offset(w * 0.49f, h * 0.55f)
            val bot = Offset(w * 0.69f, h * 0.70f)
            val stroke = Stroke(width = maxOf(1f, w * 0.052f), cap = StrokeCap.Round)
            drawLine(Color.White.copy(alpha = 0.9f), left, top, strokeWidth = stroke.width, cap = StrokeCap.Round)
            drawLine(Color.White.copy(alpha = 0.9f), left, mid, strokeWidth = stroke.width, cap = StrokeCap.Round)
            drawLine(Color.White.copy(alpha = 0.9f), mid, top, strokeWidth = stroke.width, cap = StrokeCap.Round)
            drawLine(Color.White.copy(alpha = 0.9f), mid, bot, strokeWidth = stroke.width, cap = StrokeCap.Round)
            drawLine(Color.White.copy(alpha = 0.9f), top, bot, strokeWidth = stroke.width, cap = StrokeCap.Round)
            drawCircle(Color.White, w * 0.105f, top)
            drawCircle(Color.White, w * 0.078f, mid)
            drawCircle(Color.White, w * 0.072f, left)
            drawCircle(Color.White, w * 0.070f, bot)
        }
    }
}

@Composable
fun SkyCard(modifier: Modifier = Modifier, padding: Dp = 15.dp, content: @Composable () -> Unit) {
    Box(
        modifier = modifier
            .clip(RoundedCornerShape(14.dp))
            .background(CardColor)
            .border(1.dp, Hairline, RoundedCornerShape(14.dp))
            .padding(padding)
    ) { content() }
}

// Keep input and cursor state inside the editor. Switching tabs no longer needs
// the legacy CoreTextField value/selection synchronization or floating-label animation.
@Composable
fun SkyTextField(state: TextFieldState, label: String, lineLimits: TextFieldLineLimits = TextFieldLineLimits.SingleLine) {
    var focused by remember { mutableStateOf(false) }
    val outline = if (focused) Accent else Color.Gray
    BasicTextField(
        state = state,
        modifier = Modifier.fillMaxWidth().onFocusChanged { focused = it.isFocused },
        lineLimits = lineLimits,
        textStyle = MaterialTheme.typography.bodyLarge,
        cursorBrush = SolidColor(Accent),
        decorator = { editor ->
            Column(Modifier.border(1.dp, outline, RoundedCornerShape(6.dp)).padding(horizontal = 12.dp, vertical = 7.dp)) {
                Text(label, fontSize = 12.sp, color = outline)
                editor()
            }
        }
    )
}

fun protocolColor(protocol: ProxyProtocol) = when (protocol) {
    ProxyProtocol.vless -> Color(0xFF1D6FEA)
    ProxyProtocol.vmess -> Color(0xFF5856D6)
    ProxyProtocol.ss -> Color(0xFF30B0C7)
    ProxyProtocol.trojan -> Color(0xFFAF52DE)
    ProxyProtocol.socks5 -> Color(0xFFFF9500)
    ProxyProtocol.http -> Color.Gray
}

@Composable
fun ProtocolBadge(protocolType: ProxyProtocol) {
    val color = protocolColor(protocolType)
    Text(
        protocolType.badgeLabel,
        color = color,
        fontSize = 10.sp,
        modifier = Modifier
            .clip(RoundedCornerShape(50))
            .background(color.copy(alpha = 0.12f))
            .padding(horizontal = 6.dp, vertical = 2.dp)
    )
}

@Composable
fun PolicyBadge(policy: RulePolicy) {
    val color = when (policy) {
        RulePolicy.Proxy -> Color(0xFF1D6FEA)
        RulePolicy.Direct -> Color(0xFF34C759)
        RulePolicy.Reject -> Color(0xFFFF3B30)
    }
    Text(
        policy.raw,
        color = color,
        fontSize = 11.sp,
        modifier = Modifier
            .clip(RoundedCornerShape(50))
            .background(color.copy(alpha = 0.12f))
            .padding(horizontal = 7.dp, vertical = 3.dp)
    )
}

fun latencyColor(status: LatencyStatus) = when (status) {
    LatencyStatus.Untested, LatencyStatus.Testing -> Color.Gray
    is LatencyStatus.Reachable -> when {
        status.ms < 100 -> Color(0xFF34C759)
        status.ms <= 250 -> Color(0xFFFF9500)
        else -> Color(0xFFFF3B30)
    }
    LatencyStatus.Timeout, is LatencyStatus.Failed -> Color(0xFFFF3B30)
}
