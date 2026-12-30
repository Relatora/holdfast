package dev.holdfast.holdfast.car

import android.Manifest
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.content.res.Configuration
import android.util.Log
import androidx.car.app.AppManager
import androidx.car.app.CarAppService
import androidx.car.app.Screen
import androidx.car.app.ScreenManager
import androidx.car.app.Session
import androidx.car.app.navigation.NavigationManager
import androidx.car.app.navigation.NavigationManagerCallback
import androidx.car.app.navigation.model.Destination
import androidx.car.app.navigation.model.Step
import androidx.car.app.navigation.model.Trip
import androidx.car.app.validation.HostValidator
import androidx.core.app.NotificationChannelCompat
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.app.ServiceCompat
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.LifecycleOwner
import dev.holdfast.holdfast.EngineKeeper
import dev.holdfast.holdfast.R

/**
 * Where Android Auto finds Holdfast. It only shows the trip: the Flutter app
 * plans it, follows it and decides what is dangerous (see [CarLink]). The car
 * starts that app itself if it isn't running.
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

    override fun onCreateSession(): Session {
        val session = HoldfastSession(onLocationAllowed = ::stayInFront)
        // Nobody has to open Holdfast on the phone, and closing it there
        // leaves the car's screen alone.
        EngineKeeper.hold(this, session)
        stayInFront()
        session.lifecycle.addObserver(object : DefaultLifecycleObserver {
            override fun onDestroy(owner: LifecycleOwner) {
                ServiceCompat.stopForeground(this@HoldfastCarService, ServiceCompat.STOP_FOREGROUND_REMOVE)
                CarLink.carConnected(false) { EngineKeeper.release(session) }
            }
        })
        return session
    }

    /**
     * Android counts a car's screen as the background, where an app isn't
     * told where it is unless a service of its own is in the foreground, with
     * a notice on the phone.
     *
     * The notice is the one the location plugin shows while it follows you
     * (see lib/location/locator.dart), under the same number, so there is
     * one and not two.
     */
    private fun stayInFront() {
        if (checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) != PackageManager.PERMISSION_GRANTED &&
            checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) != PackageManager.PERMISSION_GRANTED
        ) {
            return // Asked for on the car's screen.
        }
        val channel = NotificationChannelCompat.Builder(NOTICE_CHANNEL, NotificationManagerCompat.IMPORTANCE_LOW)
            .setName("Guidance")
            .build()
        NotificationManagerCompat.from(this).createNotificationChannel(channel)
        val notice = NotificationCompat.Builder(this, NOTICE_CHANNEL)
            .setSmallIcon(R.drawable.ic_guiding)
            .setContentTitle("Holdfast is following your position")
            .setContentText("Until you end the trip or leave the car.")
            .setOngoing(true)
            .build()
        try {
            ServiceCompat.startForeground(this, NOTICE, notice, ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION)
        } catch (e: RuntimeException) {
            // Refused from the background: the car then says it can't tell
            // where you are, which opening the app on the phone puts right.
            Log.w("Holdfast", "No foreground service for the car", e)
        }
    }

    private companion object {
        // Both from geolocator's GeolocatorLocationService.
        const val NOTICE = 75415
        const val NOTICE_CHANNEL = "geolocator_channel_01"
    }
}

/** One connection to one car. */
class HoldfastSession(private val onLocationAllowed: () -> Unit = {}) : Session() {
    /** Lazy: a session has no context to draw with until it is created. */
    private val map by lazy { CarMap(carContext) }
    private lateinit var navigation: NavigationManager

    private lateinit var notices: CarNotices

    /** The car has been told a trip is on. */
    private var guiding = false

    /**
     * Another app guides now, and the phone has yet to hear of it. The turns
     * it sends until then must not go to the car, which would throw them back.
     */
    private var takenOver = false

    private val listener = CarLink.Listener { what ->
        dress()
        map.update(what)
        if (what == "now" || what == "detached") tellCar()
        // Ended while it was paused, here or on the phone.
        if (CarLink.trip == null) notices.close()
    }

    init {
        lifecycle.addObserver(object : DefaultLifecycleObserver {
            override fun onCreate(owner: LifecycleOwner) {
                navigation = carContext.getCarService(NavigationManager::class.java)
                notices = CarNotices(carContext)
                carContext.getCarService(AppManager::class.java).setSurfaceCallback(map)
                CarLink.listen(listener)
                CarLink.carConnected(true)
            }

            override fun onDestroy(owner: LifecycleOwner) {
                CarLink.unlisten(listener)
                map.stop()
                notices.close()
            }
        })
    }

    private var main: MapScreen? = null

    override fun onCreateScreen(intent: Intent): Screen = MapScreen(carContext, map, onLocationAllowed).also {
        main = it
        hear(intent)
    }

    override fun onNewIntent(intent: Intent) = hear(intent)

    /** "Hey Google, take me home" comes as a link, as does a press on "Your trip is paused". */
    private fun hear(intent: Intent) {
        val link = intent.data ?: return
        if (link == CarNotices.GO_ON) return main?.goOn() ?: Unit
        if (link.scheme.orEmpty().startsWith("geo")) main?.hear(link.toString(), search = intent.action == Intent.ACTION_VIEW)
    }

    override fun onCarConfigurationChanged(newConfiguration: Configuration) {
        dress()
        // The pictures on a list are coloured for the light they were made in.
        carContext.getCarService(ScreenManager::class.java).top.invalidate()
    }

    /** The car says when it is dark; night vision is chosen on the phone. */
    private fun dress() {
        val colors = CarTheme.now(carContext.isDarkMode)
        if (map.colors !== colors) map.colors = colors
    }

    /**
     * Keeps the car's own idea of the trip (the instrument cluster, the
     * "navigating" chip) in step with ours.
     */
    private fun tellCar() {
        val now = CarLink.now
        if (takenOver) return
        val on = now != null && (now.mode == CarNow.Mode.GUIDING || now.mode == CarNow.Mode.OFF_ROUTE)
        if (on && !guiding) {
            guiding = true
            navigation.setNavigationManagerCallback(object : NavigationManagerCallback {
                override fun onStopNavigation() = makeWay()

                // How Google tests a car app: drive the trip without a car.
                override fun onAutoDriveEnabled() = CarLink.ask("preview", null) {}
            })
            navigation.navigationStarted()
        } else if (!on && guiding) {
            guiding = false
            navigation.navigationEnded()
            navigation.clearNavigationManagerCallback()
            notices.quiet()
        }
        if (on) {
            navigation.updateTrip(trip(now))
            notices.guiding(now)
        }
    }

    /**
     * Another app has started guiding. Two voices are worse than one, so ours
     * stops; but where the trip goes is kept, as nobody asked to end it.
     */
    private fun makeWay() {
        val destination = CarLink.now?.destination.orEmpty()
        takenOver = true
        guiding = false
        notices.quiet()
        CarLink.ask("pause", null) {
            // Every turn from before has arrived by now: answers wait in line.
            takenOver = false
            notices.paused(destination)
            main?.showPaused()
        }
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
