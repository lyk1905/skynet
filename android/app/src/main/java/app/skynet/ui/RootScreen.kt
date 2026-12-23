package app.skynet.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Bolt
import androidx.compose.material.icons.outlined.MonitorHeart
import androidx.compose.material.icons.outlined.Settings
import androidx.compose.material.icons.outlined.Tune
import androidx.compose.material3.Icon
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.skynet.core.SkynetStore
import app.skynet.core.StoreState

enum class AppTab(val label: String) { Home("Home"), Config("Config"), Data("Data"), Settings("Settings") }

@Composable
fun SkynetRoot(
    store: SkynetStore,
    state: StoreState,
    onToggleConnection: () -> Unit
) {
    var tab by remember { mutableStateOf(AppTab.Home) }
    Scaffold(
        containerColor = CanvasColor,
        bottomBar = {
            NavigationBar(containerColor = CardColor) {
                AppTab.entries.forEach { item ->
                    val selected = tab == item
                    val color = if (selected) Accent else Color.DarkGray
                    Column(
                        Modifier.weight(1f)
                            .selectable(selected, role = Role.Tab) { tab = item }
                            .padding(vertical = 10.dp),
                        horizontalAlignment = Alignment.CenterHorizontally
                    ) {
                        Icon(
                            when (item) {
                                AppTab.Home -> Icons.Outlined.Bolt
                                AppTab.Config -> Icons.Outlined.Tune
                                AppTab.Data -> Icons.Outlined.MonitorHeart
                                AppTab.Settings -> Icons.Outlined.Settings
                            },
                            contentDescription = null,
                            tint = color,
                            modifier = Modifier
                                .background(if (selected) Accent.copy(alpha = 0.12f) else Color.Transparent, CircleShape)
                                .padding(horizontal = 20.dp, vertical = 4.dp)
                        )
                        Text(item.label, color = color, fontSize = 12.sp)
                    }
                }
            }
        }
    ) { padding ->
        when (tab) {
            AppTab.Home -> HomeScreen(store, state, onToggleConnection, Modifier.padding(padding))
            AppTab.Config -> ConfigScreen(store, state, Modifier.padding(padding))
            AppTab.Data -> DataScreen(store, state, Modifier.padding(padding))
            AppTab.Settings -> SettingsScreen(store, state, Modifier.padding(padding))
        }
    }
}
