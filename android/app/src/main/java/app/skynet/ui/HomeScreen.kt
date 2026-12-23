package app.skynet.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.input.TextFieldLineLimits
import androidx.compose.foundation.text.input.TextFieldState
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.Circle
import androidx.compose.material.icons.outlined.Speed
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.skynet.core.ByteFormatter
import app.skynet.core.ConnectionState
import app.skynet.core.ProxyNode
import app.skynet.core.ProxyProtocol
import app.skynet.core.SkynetStore
import app.skynet.core.StoreState
import kotlinx.coroutines.launch

@Composable
fun HomeScreen(
    store: SkynetStore,
    state: StoreState,
    onToggleConnection: () -> Unit,
    modifier: Modifier = Modifier
) {
    var showManual by remember { mutableStateOf(false) }
    var showImport by remember { mutableStateOf(false) }
    var showSub by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    val groups = remember(state.nodes, state.subscriptions) { state.groupedNodes }
    val selected = remember(state.nodes, state.selectedNodeId) { state.selectedNode }
    LazyColumn(
        modifier = modifier.fillMaxSize().background(CanvasColor).padding(horizontal = 16.dp, vertical = 8.dp)
    ) {
        item {
            HomeHeader(
                state, selected, onToggleConnection,
                onTestAll = { scope.launch { store.testAllLatency() } },
                onManual = { showManual = true },
                onImport = { showImport = true },
                onSubscription = { showSub = true }
            )
        }
        groups.forEach { group ->
            item {
                Text(group.title.uppercase(), color = Color.Gray, fontSize = 12.sp, fontWeight = FontWeight.SemiBold,
                    modifier = Modifier.padding(top = 12.dp, bottom = 7.dp))
                if (group.nodes.isEmpty()) {
                    SkyCard(Modifier.fillMaxWidth(), 0.dp) {
                        Column(Modifier.fillMaxWidth().padding(24.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                            Text("No servers in this group", color = Color.Gray)
                            Spacer(Modifier.height(8.dp))
                            Button(onClick = { showManual = true }) { Text("Add Proxy Node") }
                        }
                    }
                }
            }
            items(group.nodes, key = { it.id }) { node ->
                NodeRow(store, state, node, selected?.id == node.id) { scope.launch { store.testLatency(node) } }
            }
        }
    }

    if (showManual) {
        NodeEditorDialog(onDismiss = { showManual = false }) { store.addNode(it) }
    }
    if (showImport) {
        TextImportDialog("Import URI", onDismiss = { showImport = false }) { text ->
            scope.launch { store.importNodes(text) }
        }
    }
    if (showSub) {
        SubscriptionDialog(onDismiss = { showSub = false }) { name, url ->
            scope.launch { store.addSubscription(name, url) }
        }
    }
}

@Composable
private fun HomeHeader(
    state: StoreState,
    selected: ProxyNode?,
    onToggleConnection: () -> Unit,
    onTestAll: () -> Unit,
    onManual: () -> Unit,
    onImport: () -> Unit,
    onSubscription: () -> Unit
) {
    var menu by remember { mutableStateOf(false) }
    val accent = when (state.connectionState) {
        ConnectionState.Connected -> Color(0xFF34C759)
        ConnectionState.Connecting, ConnectionState.Disconnecting -> Color(0xFFFF9500)
        ConnectionState.Failed -> Color(0xFFFF3B30)
        ConnectionState.Disconnected -> Color.Gray
    }

    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            SkynetBrandIcon(28.dp)
            Spacer(Modifier.width(10.dp))
            Text("skynet", fontSize = 22.sp, fontWeight = FontWeight.Bold)
            Spacer(Modifier.weight(1f))
            IconButton(onClick = onTestAll, enabled = state.nodes.isNotEmpty() && !state.isTestingAllLatency) {
                Icon(Icons.Outlined.Speed, contentDescription = "Test Latency")
            }
            IconButton(onClick = { menu = true }) {
                Icon(Icons.Outlined.Add, contentDescription = "Add Node")
            }
            DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                DropdownMenuItem(text = { Text("Add Node Manually") }, onClick = { menu = false; onManual() })
                DropdownMenuItem(text = { Text("Import URI / Batch Paste") }, onClick = { menu = false; onImport() })
                DropdownMenuItem(text = { Text("Add Subscription URL") }, onClick = { menu = false; onSubscription() })
            }
        }

        SkyCard(Modifier.fillMaxWidth(), 16.dp) {
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text(state.connectionState.label, fontWeight = FontWeight.SemiBold, fontSize = 18.sp, color = accent)
                        val node = selected
                        if (node != null) {
                            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                Text(node.name, color = Color.Gray, fontSize = 14.sp)
                                ProtocolBadge(node.protocolType)
                            }
                        } else {
                            Text("No proxy node selected", color = Color.Gray, fontSize = 14.sp)
                        }
                    }
                    Switch(
                        checked = state.connectionState.isActive,
                        onCheckedChange = { onToggleConnection() },
                        enabled = !state.changingConnection && state.connectionState != ConnectionState.Disconnecting
                    )
                }
                Row(Modifier.fillMaxWidth()) {
                    Metric("Uptime", ByteFormatter.formatDuration(state.uptimeSeconds), "Packet Tunnel", Modifier.weight(1f))
                    Metric("Upload", ByteFormatter.formatRate(state.trafficStats.uploadBytesPerSec), ByteFormatter.formatBytes(state.trafficStats.totalUploadBytes), Modifier.weight(1f))
                    Metric("Download", ByteFormatter.formatRate(state.trafficStats.downloadBytesPerSec), ByteFormatter.formatBytes(state.trafficStats.totalDownloadBytes), Modifier.weight(1f))
                }
                state.lastErrorMessage?.let {
                    Text(it, color = Color(0xFFFF9500), fontSize = 12.sp)
                }
            }
        }

        SkyCard(Modifier.fillMaxWidth(), 14.dp) {
            Column {
                Text("Global proxy · IPv4 + IPv6", fontWeight = FontWeight.SemiBold)
                Text(
                    "TCP and proxied DNS. Other UDP requires SS, VMess, VLESS or Trojan. Disconnect to change nodes. Config rules are for preview only.",
                    color = Color.Gray,
                    fontSize = 12.sp
                )
            }
        }

    }
}

@Composable
private fun Metric(title: String, primary: String, secondary: String, modifier: Modifier) {
    Column(modifier) {
        Text(title, color = Color.Gray, fontSize = 11.sp)
        Text(primary, fontWeight = FontWeight.SemiBold, fontSize = 14.sp)
        Text(secondary, color = Color.Gray, fontSize = 11.sp)
    }
}

@Composable
private fun NodeRow(store: SkynetStore, state: StoreState, node: ProxyNode, selected: Boolean, onTestLatency: () -> Unit) {
    val latency = state.latencyStatuses[node.id]
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .background(CardColor)
            .clickable(enabled = !state.connectionState.isActive) { store.selectNode(node) }
            .background(if (selected) Accent.copy(alpha = 0.07f) else Color.Transparent)
            .padding(horizontal = 14.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Icon(
            if (selected) Icons.Filled.CheckCircle else Icons.Outlined.Circle,
            contentDescription = null,
            tint = if (selected) Accent else Color.Gray.copy(alpha = 0.45f)
        )
        Spacer(Modifier.width(11.dp))
        Column(Modifier.weight(1f)) {
            Row {
                Text(node.name, fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium, modifier = Modifier.weight(1f))
                Text(
                    latency?.displayText ?: "--",
                    color = latencyColor(latency ?: app.skynet.core.LatencyStatus.Untested),
                    fontSize = 12.sp,
                    modifier = Modifier
                        .clip(CircleShape)
                        .clickable { onTestLatency() }
                        .padding(horizontal = 8.dp, vertical = 4.dp)
                )
            }
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                ProtocolBadge(node.protocolType)
                Text(node.addressDisplay, color = Color.Gray, fontSize = 12.sp, fontFamily = FontFamily.Monospace)
                if (node.tls) Text("TLS", color = Color.Gray, fontSize = 10.sp)
            }
        }
    }
}

@Composable
private fun NodeEditorDialog(onDismiss: () -> Unit, onSave: (ProxyNode) -> Unit) {
    val name = remember { TextFieldState() }
    val host = remember { TextFieldState() }
    val port = remember { TextFieldState("443") }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("Add Node") },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                SkyTextField(name, "Name")
                SkyTextField(host, "Host")
                SkyTextField(port, "Port")
            }
        },
        confirmButton = {
            TextButton(onClick = {
                val p = port.text.toString().toIntOrNull() ?: return@TextButton
                val address = host.text.toString()
                onSave(ProxyNode(name = name.text.toString().ifBlank { "$address:$p" }, protocolType = ProxyProtocol.vless, host = address, port = p, tls = true, method = "none"))
                onDismiss()
            }) { Text("Save") }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text("Cancel") } }
    )
}

@Composable
private fun TextImportDialog(title: String, onDismiss: () -> Unit, onImport: (String) -> Unit) {
    val text = remember { TextFieldState() }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(title) },
        text = { SkyTextField(text, "Proxy URIs", TextFieldLineLimits.MultiLine(5, 8)) },
        confirmButton = { TextButton(onClick = { onImport(text.text.toString()); onDismiss() }) { Text("Import") } },
        dismissButton = { TextButton(onClick = onDismiss) { Text("Cancel") } }
    )
}

@Composable
private fun SubscriptionDialog(onDismiss: () -> Unit, onAdd: (String, String) -> Unit) {
    val name = remember { TextFieldState() }
    val url = remember { TextFieldState() }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("Add Subscription") },
        text = {
            Column {
                SkyTextField(name, "Name")
                SkyTextField(url, "URL")
            }
        },
        confirmButton = { TextButton(onClick = { onAdd(name.text.toString(), url.text.toString()); onDismiss() }) { Text("Add") } },
        dismissButton = { TextButton(onClick = onDismiss) { Text("Cancel") } }
    )
}
