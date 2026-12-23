package app.skynet

import android.app.Activity
import android.content.Intent
import android.net.VpnService
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.lifecycle.lifecycleScope
import app.skynet.ui.SkynetRoot
import app.skynet.ui.SkynetTheme
import kotlinx.coroutines.launch

class MainActivity : ComponentActivity() {
    private val vpnPermission = registerForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
        val app = application as SkynetApplication
        lifecycleScope.launch {
            if (result.resultCode == Activity.RESULT_OK) app.store.connect()
            else app.store.refreshTunnel()
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val app = application as SkynetApplication
        lifecycleScope.launch { app.store.observeTunnel() }
        setContent {
            val state by app.store.state.collectAsState()
            SkynetTheme {
                SkynetRoot(
                    store = app.store,
                    state = state,
                    onToggleConnection = {
                        lifecycleScope.launch {
                            if (state.connectionState.isActive) {
                                app.store.disconnect()
                            } else {
                                val prepare = VpnService.prepare(this@MainActivity)
                                if (prepare != null) vpnPermission.launch(prepare)
                                else app.store.connect()
                            }
                        }
                    }
                )
            }
        }
    }

    override fun onResume() {
        super.onResume()
        val store = (application as SkynetApplication).store
        lifecycleScope.launch(kotlinx.coroutines.Dispatchers.Default) {
            store.refreshTunnel()
        }
    }
}
