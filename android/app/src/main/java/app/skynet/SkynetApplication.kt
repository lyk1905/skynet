package app.skynet

import android.app.Application
import app.skynet.core.SkynetStore
import app.skynet.vpn.SystemVpnController
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import java.io.File

class SkynetApplication : Application() {
    lateinit var store: SkynetStore
        private set
    lateinit var vpnController: SystemVpnController
        private set
    val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    override fun onCreate() {
        super.onCreate()
        vpnController = SystemVpnController(this)
        store = SkynetStore(
            storageFile = File(filesDir, "skynet/state.json"),
            tunnelController = vpnController,
            scope = scope
        )
    }
}
