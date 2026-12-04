package com.clei.clei_mobile

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import org.json.JSONArray
import org.json.JSONObject
import java.net.NetworkInterface

/** Informações de rede para o núcleo Go (o Android bloqueia net.Interfaces() no Go). */
object NetInfo {
    fun interfacesJson(): String {
        val arr = JSONArray()
        try {
            val ifs = NetworkInterface.getNetworkInterfaces() ?: return "[]"
            for (ni in ifs) {
                val addrs = JSONArray()
                for (ia in ni.interfaceAddresses) {
                    val host = ia.address?.hostAddress?.substringBefore('%') ?: continue
                    addrs.put("$host/${ia.networkPrefixLength}")
                }
                arr.put(JSONObject().apply {
                    put("name", ni.name)
                    put("index", ni.index)
                    put("mtu", try { ni.mtu } catch (_: Exception) { 1500 })
                    put("up", ni.isUp)
                    put("loopback", ni.isLoopback)
                    put("p2p", ni.isPointToPoint)
                    put("multicast", ni.supportsMulticast())
                    put("broadcast", ni.interfaceAddresses.any { it.broadcast != null })
                    put("addrs", addrs)
                })
            }
        } catch (_: Exception) {
        }
        return arr.toString()
    }

    /** Acompanha a rede ativa e avisa o Go qual interface é a rota padrão. */
    fun watchDefaultRoute(context: Context, onChange: (String) -> Unit) {
        val cm = context.getSystemService(ConnectivityManager::class.java) ?: return
        fun report(n: Network?) {
            val name = n?.let { cm.getLinkProperties(it)?.interfaceName } ?: return
            onChange(name)
        }
        report(cm.activeNetwork)
        cm.registerDefaultNetworkCallback(object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) = report(network)
            override fun onLinkPropertiesChanged(network: Network, lp: android.net.LinkProperties) {
                lp.interfaceName?.let(onChange)
            }
        })
    }
}
