package app.skynet.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.MonitorHeart
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.skynet.core.ByteFormatter
import app.skynet.core.ConnectionState
import app.skynet.core.SkynetStore
import app.skynet.core.StoreState
import java.text.DateFormat
import java.util.Date

@Composable
fun DataScreen(store: SkynetStore, state: StoreState, modifier: Modifier = Modifier) {
    Column(
        modifier = modifier
            .fillMaxSize()
            .background(CanvasColor)
            .verticalScroll(rememberScrollState())
            .padding(16.dp)
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text("Data", fontSize = 28.sp, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
            TextButton(onClick = { store.clearLogs() }, enabled = state.connectionLogs.isNotEmpty()) {
                Text("Clear")
            }
        }
        Text(
            if (state.connectionState == ConnectionState.Connected) "Current session" else "Last session",
            fontWeight = FontWeight.SemiBold,
            fontSize = 18.sp
        )
        Spacer(Modifier.height(12.dp))
        if (state.hasTelemetry) {
            val stats = state.trafficStats
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Tile("Upload", ByteFormatter.formatBytes(stats.totalUploadBytes), ByteFormatter.formatRate(stats.uploadBytesPerSec), Modifier.weight(1f))
                Tile("Download", ByteFormatter.formatBytes(stats.totalDownloadBytes), ByteFormatter.formatRate(stats.downloadBytesPerSec), Modifier.weight(1f))
            }
            Spacer(Modifier.height(8.dp))
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Tile("Flows", stats.totalRequests.toString(), "${stats.activeConnections} active", Modifier.weight(1f))
                Tile("Blocked", stats.rejectedRequests.toString(), "UDP or flow limit", Modifier.weight(1f))
            }
            Text(
                "Payload bytes at the proxy bridge. One flow can carry many requests. Health checks are excluded.",
                color = Color.Gray,
                fontSize = 12.sp,
                modifier = Modifier.padding(top = 8.dp)
            )
        }
        if (!state.hasTelemetry || state.connectionLogs.isEmpty()) {
            Column(
                Modifier.fillMaxWidth().padding(top = 48.dp),
                horizontalAlignment = Alignment.CenterHorizontally
            ) {
                Icon(Icons.Outlined.MonitorHeart, contentDescription = null, tint = Color.Gray)
                Spacer(Modifier.height(12.dp))
                Text(if (state.hasTelemetry) "No recent flows" else "No tunnel data", fontWeight = FontWeight.Bold, fontSize = 22.sp)
                Text(
                    if (state.connectionState == ConnectionState.Connected)
                        "Only measured tunnel activity appears here."
                    else
                        "Connect to a working proxy to see traffic.",
                    color = Color.Gray
                )
            }
        } else {
            Spacer(Modifier.height(12.dp))
            SkyCard(Modifier.fillMaxWidth(), 16.dp) {
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    state.connectionLogs.forEach { entry ->
                        Row(Modifier.fillMaxWidth()) {
                            Column(Modifier.weight(1f)) {
                                Text("${entry.transport} · port ${entry.port}")
                                Text(
                                    DateFormat.getTimeInstance().format(Date(entry.started * 1000)),
                                    color = Color.Gray,
                                    fontSize = 12.sp
                                )
                            }
                            Text(
                                "↑ ${ByteFormatter.formatBytes(entry.up)}  ↓ ${ByteFormatter.formatBytes(entry.down)}",
                                fontFamily = FontFamily.Monospace,
                                fontSize = 12.sp
                            )
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun Tile(title: String, value: String, detail: String, modifier: Modifier) {
    SkyCard(modifier, 14.dp) {
        Column {
            Text(title, color = Color.Gray, fontSize = 12.sp)
            Text(value, fontWeight = FontWeight.SemiBold)
            Text(detail, color = Color.Gray, fontSize = 11.sp)
        }
    }
}
