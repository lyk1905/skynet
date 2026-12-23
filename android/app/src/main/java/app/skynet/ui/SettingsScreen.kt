package app.skynet.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Slider
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.skynet.core.SkynetStore
import app.skynet.core.StoreState

@Composable
fun SettingsScreen(store: SkynetStore, state: StoreState, modifier: Modifier = Modifier) {
    Column(
        modifier = modifier
            .fillMaxSize()
            .background(CanvasColor)
            .verticalScroll(rememberScrollState())
            .padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        Text("Settings", fontSize = 28.sp, fontWeight = FontWeight.Bold)
        SkyCard(Modifier.fillMaxWidth()) {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text("Connection", fontWeight = FontWeight.SemiBold)
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text("Auto-Connect on Launch", modifier = Modifier.weight(1f))
                    Switch(
                        checked = state.settings.autoConnect,
                        onCheckedChange = { checked -> store.updateSettings { it.copy(autoConnect = checked) } }
                    )
                }
                Text("DNS over HTTPS via the selected proxy. Changes take effect on reconnect.", color = Color.Gray, fontSize = 12.sp)
                OutlinedTextField(
                    value = state.settings.dnsConfig.dohURL,
                    onValueChange = { value -> store.updateSettings { it.copy(dnsConfig = it.dnsConfig.copy(dohURL = value)) } },
                    modifier = Modifier.fillMaxWidth(),
                    label = { Text("HTTPS resolver URL") }
                )
            }
        }
        SkyCard(Modifier.fillMaxWidth()) {
            Column {
                Text("TCP latency to proxy · not a forwarding check", fontWeight = FontWeight.SemiBold)
                Text("Timeout ${"%.1f".format(state.settings.latencyTimeoutSeconds)} s", color = Color.Gray, fontSize = 12.sp)
                Slider(
                    value = state.settings.latencyTimeoutSeconds.toFloat(),
                    onValueChange = { value -> store.updateSettings { it.copy(latencyTimeoutSeconds = value.toDouble()) } },
                    valueRange = 1f..10f
                )
            }
        }
        SkyCard(Modifier.fillMaxWidth()) {
            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Text("About", fontWeight = FontWeight.SemiBold)
                Row(verticalAlignment = Alignment.CenterVertically) {
                    SkynetBrandIcon(32.dp)
                    Spacer(Modifier.width(10.dp))
                    Column(Modifier.weight(1f)) {
                        Text("skynet", fontWeight = FontWeight.SemiBold)
                        Text("Minimalist multiplatform proxy client", color = Color.Gray, fontSize = 12.sp)
                    }
                    Text("v1.1.0", color = Color.Gray, fontSize = 12.sp)
                }
                Text("Tunnel Engine: Android VpnService")
                Text("Nodes / Rules: ${state.nodes.size} nodes · ${state.rules.size} rules")
                Text(
                    "Android uses VpnService instead of Apple Packet Tunnel. Config rules stay preview-only. The app never falls back to a direct outbound.",
                    color = Color.Gray,
                    fontSize = 12.sp
                )
            }
        }
    }
}
