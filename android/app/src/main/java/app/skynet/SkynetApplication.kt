package app.skynet

import android.app.Application
import app.skynet.core.SkynetStore
import app.skynet.vpn.SystemVpnController
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.launch
import java.io.File

class SkynetApplication : Application() {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    // One initialization per process, even if the activity is recreated during restore.
    // Neither filesDir / JSON decoding nor connectivity registration runs on the UI thread.
    val store: Deferred<SkynetStore> by lazy {
        scope.async {
            SkynetStore(
                storageFile = File(filesDir, "skynet/state.json"),
                tunnelController = SystemVpnController(this@SkynetApplication),
                scope = scope
            ).also { store -> scope.launch { store.observeTunnel() } }
        }
    }
}
