package app.skynet.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.text.input.rememberTextFieldState
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.skynet.core.RoutingMode
import app.skynet.core.RuleMatchResult
import app.skynet.core.SkynetStore
import app.skynet.core.StoreState
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext

@Composable
fun ConfigScreen(store: SkynetStore, state: StoreState, modifier: Modifier = Modifier) {
    val query = rememberTextFieldState("api.github.com")
    val target = query.text.toString()
    var result by remember { mutableStateOf<RuleMatchResult?>(null) }
    LaunchedEffect(target, state.rules, state.routingMode, state.settings.activeScene) {
        result = null
        if (target.isNotBlank()) {
            delay(120)
            result = withContext(Dispatchers.Default) { store.evaluateRule(target) }
        }
    }
    Column(
        modifier = modifier.fillMaxSize().background(CanvasColor).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        Text("Config", fontSize = 28.sp, fontWeight = FontWeight.Bold)
        Text("Preview only · VPN uses global proxy", color = Color.Gray, fontSize = 13.sp)
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            RoutingMode.entries.forEach { mode ->
                FilterChip(
                    selected = state.routingMode == mode,
                    onClick = { store.setRoutingMode(mode) },
                    label = { Text(mode.name) }
                )
            }
        }
        SkyCard(Modifier.fillMaxWidth(), 14.dp) {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text("Offline rule preview", fontWeight = FontWeight.SemiBold)
                SkyTextField(query, "Domain or IP")
                result?.let {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        PolicyBadge(it.policy)
                        Text(it.ruleSummary, fontFamily = FontFamily.Monospace, fontSize = 12.sp, maxLines = 1)
                    }
                    Text(it.reason, color = Color.Gray, fontSize = 12.sp, maxLines = 2)
                }
            }
        }
        LazyColumn(verticalArrangement = Arrangement.spacedBy(4.dp), modifier = Modifier.weight(1f)) {
            items(state.rules, key = { it.id }) { rule ->
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .background(CardColor)
                        .padding(horizontal = 10.dp, vertical = 6.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Switch(checked = rule.isEnabled, onCheckedChange = { store.toggleRule(rule) })
                    Column(Modifier.weight(1f).padding(start = 8.dp)) {
                        Text("${rule.type.raw} ${rule.value}".trim(), fontFamily = FontFamily.Monospace, fontSize = 13.sp, maxLines = 1)
                        if (rule.comment.isNotEmpty()) Text(rule.comment, color = Color.Gray, fontSize = 11.sp, maxLines = 1)
                    }
                    PolicyBadge(rule.policy)
                }
            }
        }
    }
}
