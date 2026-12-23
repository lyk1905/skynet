package app.skynet.ui

import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Bolt
import androidx.compose.material.icons.outlined.MonitorHeart
import androidx.compose.material.icons.outlined.Settings
import androidx.compose.material.icons.outlined.Tune
import androidx.compose.material3.Icon
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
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
                    NavigationBarItem(
                        selected = tab == item,
                        onClick = { tab = item },
                        icon = {
                            Icon(
                                when (item) {
                                    AppTab.Home -> Icons.Outlined.Bolt
                                    AppTab.Config -> Icons.Outlined.Tune
                                    AppTab.Data -> Icons.Outlined.MonitorHeart
                                    AppTab.Settings -> Icons.Outlined.Settings
                                },
                                contentDescription = item.label
                            )
                        },
                        label = { Text(item.label) }
                    )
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
