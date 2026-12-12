package com.ajiputra.fake_gps

import android.content.Context
import android.location.Location
import java.lang.reflect.Method

/**
 * Drives the Play Services fused provider's own mock mode.
 *
 * Registering a `fused` test provider through [android.location.LocationManager] only
 * replaces AOSP's fused *proxy*; apps that call `FusedLocationProviderClient` directly
 * (Gojek, Grab, Google Maps and most dispatch apps) talk to GMS, which can keep fusing
 * the real GNSS/network estimate into its output. That is the "titik loncat-loncat"
 * symptom: fake for a second, real for a second, fake again.
 *
 * `FusedLocationProviderClient.setMockMode(true)` + `setMockLocation()` is the only
 * dependency-free way to make GMS itself ignore the real sensors. It is called through
 * reflection so the APK still has zero Play Services compile dependency and still runs
 * on a device without GMS (the calls simply become no-ops).
 *
 * The mode is global to every fused-location client while active, so [stop] must always
 * run when the service ends. The foreground service owns that lifecycle.
 */
object PlayServicesMock {

    @Volatile
    private var client: Any? = null

    @Volatile
    private var setMockModeMethod: Method? = null

    @Volatile
    private var setMockLocationMethod: Method? = null

    @Volatile
    private var unavailable = false

    /** True only after `setMockMode(true)` returned without throwing. */
    @Volatile
    var active: Boolean = false
        private set

    /** Last reflection/GMS failure, for diagnostics. Never shown as a blocking error. */
    @Volatile
    var lastError: String? = null
        private set

    @Synchronized
    fun start(context: Context) {
        if (active) return
        if (!ensureClient(context)) return

        try {
            setMockModeMethod?.invoke(client, true)
            active = true
            lastError = null
        } catch (t: Throwable) {
            active = false
            lastError = "${t.javaClass.simpleName}: ${t.message ?: "setMockMode failed"}"
        }
    }

    @Synchronized
    fun push(location: Location) {
        if (!active) return
        try {
            setMockLocationMethod?.invoke(client, location)
        } catch (t: Throwable) {
            // Do not kill the fix stream: the LocationManager test providers are still
            // delivering the same coordinate. Retry on the next tick.
            lastError = "${t.javaClass.simpleName}: ${t.message ?: "setMockLocation failed"}"
        }
    }

    /**
     * Leaves fused mock mode. Uses the same client, so no context is needed. Failure is
     * harmless: GMS clears the mode when the process dies, and the next start re-enables
     * it. A failure here only means a stale mock may linger until then.
     */
    @Synchronized
    fun stop() {
        if (!active && client == null) return
        try {
            setMockModeMethod?.invoke(client, false)
        } catch (_: Throwable) {
        }
        active = false
    }

    private fun ensureClient(context: Context): Boolean {
        client?.let { return true }
        if (unavailable) return false

        return try {
            val services = Class.forName("com.google.android.gms.location.LocationServices")
            val getter = services.getMethod(
                "getFusedLocationProviderClient",
                Context::class.java,
            )
            val instance = getter.invoke(null, context.applicationContext) ?: return false
            val type = instance.javaClass
            val mode = type.getMethod("setMockMode", java.lang.Boolean.TYPE)
            val location = type.getMethod("setMockLocation", Location::class.java)

            client = instance
            setMockModeMethod = mode
            setMockLocationMethod = location
            true
        } catch (t: Throwable) {
            // No Play Services on the device, or a version whose API differs. The
            // LocationManager providers remain the primary mechanism, so this is not
            // fatal. Cache the verdict to avoid a Class.forName on every tick.
            unavailable = true
            lastError = "${t.javaClass.simpleName}: ${t.message ?: "GMS unavailable"}"
            false
        }
    }
}
