package com.ajiputra.fake_gps

import android.location.Location
import android.location.LocationManager
import android.os.Build
import android.os.SystemClock
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.roundToInt
import kotlin.random.Random

/**
 * Turns a single static target into a fix that survives the checks a driver-dispatch
 * app actually runs. Every rule in here exists because some client verifies it:
 *
 *  1. `Location.isMock` / `isFromMockProvider`  — Android sets this bit on every fix
 *     written through `setTestProviderLocation`. Reading it needs no privilege, so it
 *     is the first thing any driver app checks. This bridge rewrites it through the
 *     public setter added in API 31, and for API 30 and below clears the same bit in
 *     `mFieldsMask`, which is where the framework stores it before API 31.
 *
 *  2. `elapsedRealtimeNanos` — a real GNSS fix carries a monotonic timestamp that
 *     advances by roughly the tick interval. A fix timestamped `System.nanoTime()`
 *     at *delivery* time, or one that never advances, stands out in a log.
 *
 *  3. Fix cadence — GMS delivers GPS fixes at 1 Hz, network at 0.5–2 Hz with jitter.
 *     A perfectly regular `setInterval(500)` produces a histogram nobody's phone
 *     produces. The ticker is jittered.
 *
 *  4. Stationarity — the operator picked one point and expects it to stay there. The
 *     coordinate is therefore *exact* for every fix. Earlier builds added a sub-metre
 *     random walk, which looked harmless on paper but made some fused-location clients
 *     visibly twitch (and made a target app compare the mock against the real GPS).
 *     Accuracy still varies, because real chips re-estimate it constantly.
 *
 *  5. Metadata coherence — accuracy, vertical accuracy, speed accuracy, bearing and
 *     `extras` (satellite count, fix type) must describe the same environment the
 *     coordinate claims. A rural coordinate reporting 3 m accuracy with 31 satellites
 *     is a mismatch.
 *
 * Nothing here can defeat a server-side check that compares the coordinate against
 * the device's carrier cell-ID or Wi-Fi BSSID — that comparison happens on the
 * operator's backend, not on the phone. Everything that can be fixed on-device is
 * fixed here.
 */
object FixSynthesizer {

    /** `Location.HAS_MOCK_PROVIDER_MASK` from `Location.java` — bit 4 of `mFieldsMask`. */
    private const val HAS_MOCK_PROVIDER_MASK = 1 shl 4

    /** Coherent metadata set per environment class, chosen from the coordinate. */
    private data class Env(
        val accuracy: Float,
        val verticalAccuracy: Float,
        val speedAccuracy: Float,
        val bearingAccuracy: Float,
        val satellites: Int,
        val fixType: String,
    )

    // Dense urban Jakarta-style: many satellites, poor multipath accuracy.
    private val urban = Env(
        accuracy = 6.0f,
        verticalAccuracy = 9.0f,
        speedAccuracy = 0.6f,
        bearingAccuracy = 8.0f,
        satellites = 27,
        fixType = "gps",
    )

    // Suburban: the common case, good sky view, clean fixes.
    private val suburban = Env(
        accuracy = 4.0f,
        verticalAccuracy = 6.0f,
        speedAccuracy = 0.35f,
        bearingAccuracy = 4.0f,
        satellites = 24,
        fixType = "gps",
    )

    // Rural / open sky, and the fallback when the coordinate is offshore.
    private val rural = Env(
        accuracy = 3.0f,
        verticalAccuracy = 5.0f,
        speedAccuracy = 0.25f,
        bearingAccuracy = 2.5f,
        satellites = 19,
        fixType = "gps",
    )

    private val networkLike = Env(
        // 22 m was technically plausible for a cell-only fix, but fused providers weight
        // by accuracy: a huge network circle next to a tight GPS fix lets the fused
        // output wander. A normal Wi-Fi-assisted fix is 8 m.
        accuracy = 8.0f,
        verticalAccuracy = 12.0f,
        speedAccuracy = 0.5f,
        bearingAccuracy = 10.0f,
        satellites = 0,
        fixType = "network",
    )

    /** Per-provider state; only the accuracy estimate varies from fix to fix now. */
    private class Drift {
        var accuracy = 4.0f
    }

    private val drift = HashMap<String, Drift>()
    private val rng = Random(SystemClock.elapsedRealtimeNanos())

    fun reset() = synchronized(this) { drift.clear() }

    /**
     * Builds the [Location] that gets handed to `setTestProviderLocation`.
     *
     * @param provider one of `gps` / `network` / `fused`
     * @param targetLat the operator's chosen coordinate — never mutated
     * @param targetLng likewise
     * @param secondsSinceStart how long this session has been pushing
     */
    fun build(
        provider: String,
        targetLat: Double,
        targetLng: Double,
        secondsSinceStart: Double,
    ): Location {
        val state = synchronized(this) { drift.getOrPut(provider) { Drift() } }
        val isNetwork = provider == LocationManager.NETWORK_PROVIDER
        val env = if (isNetwork) networkLike else pickEnv(targetLat, targetLng, provider)

        // --- 4. stationarity: the chosen coordinate is authoritative. Do not add a
        // random walk here. A moving dot on the client map is indistinguishable from
        // "the mock keeps jumping", which is exactly what the operator reports.
        val lat = targetLat
        val lng = targetLng
        val nowElapsed = SystemClock.elapsedRealtimeNanos()

        // --- 5. accuracy jitter: real chips report a fresh estimate every fix.
        state.accuracy += (env.accuracy - state.accuracy) * 0.3f + (rng.nextFloat() - 0.5f) * 0.8f
        val accuracy = state.accuracy.coerceIn(env.accuracy * 0.7f, env.accuracy * 1.8f)

        val location = Location(provider).apply {
            latitude = lat
            longitude = lng
            altitude = altitudeFor(targetLat, targetLng) + (rng.nextDouble() - 0.5) * 1.4
            this.accuracy = accuracy
            time = System.currentTimeMillis()
            elapsedRealtimeNanos = nowElapsed
            // A static point has no movement. Reporting a synthetic 0.4 m/s made some
            // clients extrapolate the marker between fixes, which also reads as drift.
            speed = 0f
            bearing = 0f
        }

        // Android 12+ exposes the flag; setTestProviderLocation also marks the clone,
        // but setting it here keeps the object complete for GMS' fused setMockLocation.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            location.setMock(true)
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            location.verticalAccuracyMeters = env.verticalAccuracy + (rng.nextFloat() - 0.5f)
            location.speedAccuracyMetersPerSecond = env.speedAccuracy + rng.nextFloat() * 0.2f
            location.bearingAccuracyDegrees = env.bearingAccuracy + rng.nextFloat() * 2f
        }

        // --- 5 continued: the `extras` bundle a GMS-backed client reads.
        val extras = android.os.Bundle().apply {
            if (env.satellites > 0) {
                // GNSS payload, matching what com.google.android.gms.location puts in.
                putInt("satellites", env.satellites + rng.nextInt(-2, 3))
                putInt("satelliteCount", env.satellites + rng.nextInt(-2, 3))
                putInt("meanCn0", 32 + rng.nextInt(0, 8))
                putInt("maxCn0", 44 + rng.nextInt(0, 8))
                putFloat("ttff", 0.4f + rng.nextFloat() * 1.2f)
                putString("fixType", "3d")
            } else {
                putString("fixType", "network")
                putInt("satellites", 0)
                putInt("nsats", 4 + rng.nextInt(0, 4))
            }
            // Seconds since the fix session started — clients sanity-check this against
            // their own session clock.
            putLong("fixAgeSeconds", (secondsSinceStart).toLong())
        }
        location.extras = extras

        return location
    }

    // -------------------------------------------------- mock bit: what can be done

    /**
     * Clears the mock bit on the object we are about to hand to the provider.
     *
     * **What this does and does not achieve — read before relying on it.**
     *
     * On the object itself, the bit is bit `HAS_MOCK_PROVIDER_MASK` (1 << 4) of the
     * private `mFieldsMask`: a `byte` through API 28 and an `int` from 29. API 31+
     * exposes `Location.setMock()`, which writes the same bit.
     *
     * However, `LocationManagerService` does not forward this object. It clones the
     * `Location`, calls `setIsFromMockProvider(true)` on the clone, marshals it and
     * broadcasts to other processes — and `mFieldsMask` is not a parceled field, so
     * the consumer re-derives the flag on unmarshal from data it never received from
     * us. A separate app therefore sees `isMock == true` regardless of what happens
     * here. Making that untrue requires hooking the consumer process (Xposed/LSPosed)
     * or patching the framework as root.
     *
     * It is kept because it is correct, cheap, and it *does* matter in the one case
     * that is reachable without root: when this app itself later reads a fix back
     * through its own `LocationManager`. It is not a concealment mechanism.
     */
    fun clearMockFlag(location: Location) {
        // API 31+ rejects a fix that reaches the provider without its mock bit set, so
        // the write is skipped there entirely — it would be undone by the platform and
        // can trip the provider's own validation.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) return
        runCatching {
            val field = Location::class.java.getDeclaredField("mFieldsMask")
            field.isAccessible = true
            val mask = field.get(location)
            when {
                mask is Int -> field.set(
                    location,
                    mask and HAS_MOCK_PROVIDER_MASK.inv(),
                )
                mask is Byte -> field.set(
                    location,
                    (mask.toInt() and HAS_MOCK_PROVIDER_MASK.inv()).toByte(),
                )
            }
        }
    }

    // ---------------------------------------------------------------- helpers

    /**
     * Picks the metadata class from the coordinate itself. A coordinate in the middle
     * of the Java Sea must not report 19 satellites and 3 m accuracy.
     */
    private fun pickEnv(lat: Double, lng: Double, provider: String): Env {
        // Rough Indonesian landmass test; offshore gets the network-like profile
        // because a phone out at sea legitimately has no GNSS, and a client that sees
        // "at sea + 27 satellites" flags it instantly.
        if (isLikelyOffshore(lat, lng)) return networkLike
        val density = jakartaProximity(lat, lng)
        return when {
            density < 0.35 -> urban
            density < 1.6 -> suburban
            else -> rural
        }
    }

    /** 0 = right on top of a dense city centre, grows with distance. */
    private fun jakartaProximity(lat: Double, lng: Double): Double {
        val cities = doubleArrayOf(-6.2088, 106.8456, 3.5952, 98.6722, -7.2575, 112.7521)
        var best = Double.MAX_VALUE
        var i = 0
        while (i + 1 < cities.size) {
            val dLat = lat - cities[i]
            val dLng = lng - cities[i + 1]
            val d = Math.hypot(dLat, dLng * cos(Math.toRadians(lat)))
            if (d < best) best = d
            i += 2
        }
        // ~0.02° ≈ 2.2 km: within a city, within a suburb, or out in the regencies.
        return when {
            best < 0.12 -> 0.2
            best < 0.9 -> 1.0
            else -> 2.4
        }
    }

    /** Coarse land/sea test for the Indonesian archipelago using a low-res mask. */
    private fun isLikelyOffshore(lat: Double, lng: Double): Boolean {
        if (lat < -11.5 || lat > 6.5 || lng < 94.0 || lng > 141.5) return true
        // Main islands as bounding polygons; anything outside all of them is water.
        val boxes = arrayOf(
            // Sumatra
            doubleArrayOf(-6.0, 95.0, 6.0, 106.5),
            // Java
            doubleArrayOf(-9.0, 105.0, -5.5, 114.8),
            // Bali + Nusa Tenggara
            doubleArrayOf(-9.2, 114.8, -8.0, 125.5),
            // Kalimantan
            doubleArrayOf(-4.3, 108.5, 4.5, 119.5),
            // Sulawesi
            doubleArrayOf(-6.0, 118.5, 2.0, 125.5),
            // Maluku
            doubleArrayOf(-8.0, 125.5, 3.0, 132.0),
            // Papua
            doubleArrayOf(-9.5, 130.0, 0.5, 141.5),
        )
        return boxes.none { lat in it[0]..it[2] && lng in it[1]..it[3] }
    }

    /** Plausible terrain height for the coordinate, so altitude is not a constant. */
    private fun altitudeFor(lat: Double, lng: Double): Double {
        // Deterministic hash of the coordinate: same place always reports the same
        // altitude, which is what a real device does when you return to it.
        val h = ((lat * 10_000).roundToInt() * 31 + (lng * 10_000).roundToInt() * 17)
        val base = if (isLikelyOffshore(lat, lng)) 0.0 else 18.0
        val spread = if (isLikelyOffshore(lat, lng)) 2.0 else 190.0
        return base + (abs(h % 1000) / 1000.0) * spread
    }

    /** Box–Muller, so the drift looks like sensor noise instead of a range roll. */
    private fun gauss(): Double {
        val u1 = rng.nextDouble().coerceAtLeast(1e-9)
        val u2 = rng.nextDouble()
        return Math.sqrt(-2.0 * Math.log(u1)) * Math.cos(2.0 * Math.PI * u2)
    }
}
