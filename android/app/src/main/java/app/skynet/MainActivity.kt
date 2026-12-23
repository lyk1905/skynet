package app.skynet

import android.app.Activity
import android.net.VpnService
import android.os.Bundle
import android.view.Gravity
import android.widget.TextView
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.lifecycle.lifecycleScope
import app.skynet.core.SkynetStore
import app.skynet.ui.SkynetRoot
import app.skynet.ui.SkynetTheme
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

class MainActivity : ComponentActivity() {
    private val store get() = (application as SkynetApplication).store
    private var toggleJob: Job? = null
    private val vpnPermission = registerForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
        lifecycleScope.launch {
            if (result.resultCode == Activity.RESULT_OK) store.await().connect()
            else store.await().refreshTunnel()
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Give Android a focusable window immediately, without exposing editable defaults.
        setContentView(TextView(this).apply {
            gravity = Gravity.CENTER
            setText(R.string.app_name)
        })
        lifecycleScope.launch {
            val ready = store.await()
            setContent {
                val state by ready.state.collectAsState()
                SkynetTheme { SkynetRoot(ready, state) { toggle(ready) } }
            }
        }
    }

    private fun toggle(ready: SkynetStore) {
        if (toggleJob?.isActive == true || ready.state.value.changingConnection) return
        toggleJob = lifecycleScope.launch {
            val state = ready.state.value
            if (state.connectionState.isActive) {
                ready.disconnect()
            } else if (state.selectedNode == null) {
                ready.connect() // Show the missing-node error without a permission prompt.
            } else {
                val prepare = withContext(Dispatchers.IO) { VpnService.prepare(this@MainActivity) }
                if (prepare != null) vpnPermission.launch(prepare) else ready.connect()
            }
        }
    }

    override fun onResume() {
        super.onResume()
        lifecycleScope.launch { store.await().refreshTunnel() }
    }
}
