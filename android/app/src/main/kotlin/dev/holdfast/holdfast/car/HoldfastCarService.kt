package dev.holdfast.holdfast.car

import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.res.Configuration
import androidx.car.app.AppManager
import androidx.car.app.CarAppService
import androidx.car.app.Screen
import androidx.car.app.Session
import androidx.car.app.navigation.NavigationManager
import androidx.car.app.navigation.NavigationManagerCallback
import androidx.car.app.navigation.model.Destination
import androidx.car.app.navigation.model.Step
import androidx.car.app.navigation.model.Trip
import androidx.car.app.validation.HostValidator
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.LifecycleOwner

/**
 * Where Android Auto finds Holdfast. It only shows the trip: the phone app
 * plans it, follows it and decides what is dangerous (see [CarLink]).
 */
class HoldfastCarService : CarAppService() {
    override fun createHostValidator(): HostValidator =
        if (applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0) {
            HostValidator.ALLOW_ALL_HOSTS_VALIDATOR
        } else {
            // Google's own list of the cars and phones that may show this.
            HostValidator.Builder(applicationContext)
                .addAllowedHosts(androidx.car.app.R.array.hosts_allowlist_sample)
                .build()
        }

    override fun onCreateSession(): Session = HoldfastSession()
}

/** One connection to one car. */
class HoldfastSession : Session() {
    /** Lazy: a session has no context to draw with until it is created. */
    private val map by lazy { CarMap(carContext) }
    private lateinit var navigation: NavigationManager

    /** The car has been told a trip is on. */
    private var guiding = false

    private val listener = CarLink.Listener { what ->
        dress()
        map.update(what)
        if (what == "now" || what == "detached") tellCar()
    }

    init {
        lifecycle.addObserver(object : DefaultLifecycleObserver {
            override fun onCreate(owner: LifecycleOwner) {
                navigation = carContext.getCarService(NavigationManager::class.java)
                carContext.getCarService(AppManager::class.java).setSurfaceCallback(map)
                CarLink.listen(listener)
                CarLink.carConnected(true)
            }

            override fun onDestroy(owner: LifecycleOwner) {
                CarLink.unlisten(listener)
                CarLink.carConnected(false)
                map.stop()
            }
        })
    }

    override fun onCreateScreen(intent: Intent): Screen = MapScreen(carContext, map)

    override fun onCarConfigurationChanged(newConfiguration: Configuration) = dress()

    /** The car says when it is dark; night vision is chosen on the phone. */
    private fun dress() {
        val colors = when {
            CarLink.now?.nightVision == true -> CarColors.night
            carContext.isDarkMode -> CarColors.dusk
            else -> CarColors.day
        }
        if (map.colors !== colors) map.colors = colors
    }

    /**
     * Keeps the car's own idea of the trip (the instrument cluster, the
     * "navigating" chip) in step with ours.
     */
    private fun tellCar() {
        val now = CarLink.now
        val on = now != null && (now.mode == CarNow.Mode.GUIDING || now.mode == CarNow.Mode.OFF_ROUTE)
        if (on && !guiding) {
            guiding = true
            navigation.setNavigationManagerCallback(object : NavigationManagerCallback {
                // Another app has started guiding: two voices are worse than one.
                override fun onStopNavigation() = CarLink.ask("end", null) {}

                // How Google tests a car app: drive the trip without a car.
                override fun onAutoDriveEnabled() = CarLink.ask("preview", null) {}
            })
            navigation.navigationStarted()
        } else if (!on && guiding) {
            guiding = false
            navigation.navigationEnded()
            navigation.clearNavigationManagerCallback()
        }
        if (on) navigation.updateTrip(trip(now))
    }

    private fun trip(now: CarNow): Trip {
        val next = now.next
        if (next == null || now.mode == CarNow.Mode.OFF_ROUTE) return Trip.Builder().setLoading(true).build()
        val left = CarFormat.estimate(now)
        // When you get to the turn: the share of the way that is up to it.
        val seconds = if (now.leftMeters <= 0) 0 else (now.leftSeconds * (next.meters / now.leftMeters)).toLong()
        val toTurn = CarFormat.estimate(
            now.copy(
                leftMeters = next.meters,
                leftSeconds = seconds,
                arrives = now.arrives - (now.leftSeconds - seconds) * 1000,
            ),
        )
        return Trip.Builder()
            .addStep(Step.Builder(next.text).setManeuver(CarIcons.maneuver(next.kind)).build(), toTurn)
            .addDestination(Destination.Builder().setName(now.destination.ifEmpty { "Destination" }).build(), left)
            .build()
    }
}
