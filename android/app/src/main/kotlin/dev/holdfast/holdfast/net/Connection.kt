package dev.holdfast.holdfast.net

import android.content.Context
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * `holdfast/connection`. `isFree()`: whether there is Wi-Fi, or a cable, that
 * nobody pays for by the gigabyte. `hasInternet()`: whether there is any
 * internet. See lib/platform/connection.dart.
 */
internal object Connection {
    fun attach(context: Context, messenger: BinaryMessenger) {
        val networks = context.getSystemService(ConnectivityManager::class.java)
        MethodChannel(messenger, "holdfast/connection").setMethodCallHandler { call, result ->
            when (call.method) {
                "isFree" -> result.success(networks != null && isFree(networks))
                "hasInternet" -> result.success(networks == null || hasInternet(networks))
                else -> result.notImplemented()
            }
        }
    }

    /**
     * Looks at all of them, not at the one in use: with a VPN that is the VPN,
     * which may say nothing about what is under it. Android prefers a free
     * network that works to mobile data, so when there is one, it is used.
     */
    fun isFree(networks: ConnectivityManager): Boolean = networks.has { isFree(it::hasTransport, it::hasCapability) }

    /** The same: a VPN stays up where there is no signal, so it doesn't count. */
    fun hasInternet(networks: ConnectivityManager): Boolean = networks.has { hasInternet(it::hasCapability) }

    @Suppress("DEPRECATION") // Its successor is a callback, for an answer that is needed once.
    private fun ConnectivityManager.has(wanted: (NetworkCapabilities) -> Boolean): Boolean =
        allNetworks.any { network -> getNetworkCapabilities(network)?.let(wanted) == true }

    fun isFree(transport: (Int) -> Boolean, capability: (Int) -> Boolean): Boolean =
        (transport(NetworkCapabilities.TRANSPORT_WIFI) || transport(NetworkCapabilities.TRANSPORT_ETHERNET)) &&
            hasInternet(capability) &&
            capability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED)

    fun hasInternet(capability: (Int) -> Boolean): Boolean =
        capability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN) &&
            capability(NetworkCapabilities.NET_CAPABILITY_INTERNET) &&
            // Connected to a router that has no internet, the phone uses mobile data.
            capability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
}
