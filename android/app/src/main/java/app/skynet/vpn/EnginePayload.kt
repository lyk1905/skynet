package app.skynet.vpn

import app.skynet.core.TunnelConfigurationPayload
import org.json.JSONObject

object EnginePayload {
    fun encode(configuration: TunnelConfigurationPayload): String {
        val node = configuration.node
        val nodeJson = JSONObject()
            .put("protocolType", node.protocolType.name)
            .put("host", node.host)
            .put("username", node.username)
            .put("password", node.password)
            .put("uuid", node.uuid)
            .put("method", node.method)
            .put("network", node.network.name)
            .put("sni", node.sni)
            .put("wsPath", node.wsPath)
            .put("wsHost", node.wsHost)
            .put("flow", node.flow)
            .put("obfs", node.obfs)
            .put("port", node.port)
            .put("alterId", node.alterId)
            .put("tls", node.tls)
            .put("allowInsecure", node.allowInsecure)
        return JSONObject()
            .put("id", configuration.id)
            .put("node", nodeJson)
            .put("dnsConfig", JSONObject().put("dohURL", configuration.dnsConfig.dohURL))
            .toString()
    }
}
