package dev.holdfast.holdfast.net

import android.net.NetworkCapabilities.NET_CAPABILITY_INTERNET
import android.net.NetworkCapabilities.NET_CAPABILITY_NOT_METERED
import android.net.NetworkCapabilities.NET_CAPABILITY_NOT_VPN
import android.net.NetworkCapabilities.NET_CAPABILITY_VALIDATED
import android.net.NetworkCapabilities.TRANSPORT_CELLULAR
import android.net.NetworkCapabilities.TRANSPORT_ETHERNET
import android.net.NetworkCapabilities.TRANSPORT_WIFI
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ConnectionTest {
    private val good =
        setOf(NET_CAPABILITY_INTERNET, NET_CAPABILITY_NOT_VPN, NET_CAPABILITY_VALIDATED, NET_CAPABILITY_NOT_METERED)

    private fun free(transport: Int, capabilities: Set<Int> = good) =
        Connection.isFree({ it == transport }, { it in capabilities })

    @Test
    fun `Wi-Fi and a cable are free`() {
        assertTrue(free(TRANSPORT_WIFI))
        assertTrue(free(TRANSPORT_ETHERNET))
    }

    @Test
    fun `mobile data is not, whatever the plan says`() = assertFalse(free(TRANSPORT_CELLULAR))

    @Test
    fun `nor is somebody's hotspot, a VPN by itself, or Wi-Fi without internet`() {
        for (missing in good) assertFalse(free(TRANSPORT_WIFI, good - missing))
    }

    @Test
    fun `internet that is paid for is internet, one that doesn't work is not`() {
        assertTrue(Connection.hasInternet { it in good - NET_CAPABILITY_NOT_METERED })
        for (missing in good - NET_CAPABILITY_NOT_METERED) assertFalse(Connection.hasInternet { it in good - missing })
    }
}
