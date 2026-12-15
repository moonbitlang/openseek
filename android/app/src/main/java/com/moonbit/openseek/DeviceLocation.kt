package com.moonbit.openseek

import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.content.pm.PackageManager
import android.location.Geocoder
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.location.LocationRequest
import android.os.Build
import android.os.Bundle
import android.os.CancellationSignal
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.webkit.WebView
import androidx.activity.ComponentActivity
import androidx.activity.result.contract.ActivityResultContracts
import androidx.core.content.ContextCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.webkit.JavaScriptReplyProxy
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature
import org.json.JSONObject
import java.time.Instant
import java.util.Locale
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

internal enum class LocationAccuracy(val wireName: String) {
    APPROXIMATE("approximate"),
    PRECISE("precise");

    companion object {
        fun parse(requestJson: String?): LocationAccuracy {
            if (requestJson.isNullOrBlank()) return PRECISE
            val desired = runCatching {
                JSONObject(requestJson).optString("desired_accuracy", "")
            }.getOrDefault("")
            return if (desired == APPROXIMATE.wireName) APPROXIMATE else PRECISE
        }
    }
}

internal data class PlaceSummary(
    val country: String? = null,
    val province: String? = null,
    val city: String? = null,
    val district: String? = null,
    val street: String? = null,
    val neighborhood: String? = null,
    val formattedAddress: String? = null,
) {
    fun toJson(): JSONObject? {
        val json = JSONObject()
        country?.let { json.put("country", it) }
        province?.let { json.put("province", it) }
        city?.let { json.put("city", it) }
        district?.let { json.put("district", it) }
        street?.let { json.put("street", it) }
        neighborhood?.let { json.put("neighborhood", it) }
        formattedAddress?.let { json.put("formatted_address", it) }
        return if (json.length() == 0) null else json
    }

    companion object {
        fun build(
            country: String?,
            province: String?,
            city: String?,
            district: String?,
            street: String?,
            neighborhood: String?,
            addressLine: String? = null,
        ): PlaceSummary? {
            fun clean(value: String?): String? = value?.trim()?.takeIf { it.isNotEmpty() }

            val cleanCountry = clean(country)
            val cleanProvince = clean(province)
            val cleanCity = clean(city)
            val cleanDistrict = clean(district)
            val cleanStreet = clean(street)
            val cleanNeighborhood = clean(neighborhood)?.takeIf { it != cleanStreet }
            val cleanLine = clean(addressLine)

            val parts = mutableListOf<String>()
            for (part in listOf(cleanProvince, cleanCity, cleanDistrict, cleanStreet, cleanNeighborhood)) {
                if (part != null && part !in parts) {
                    parts.add(part)
                }
            }
            val hasCjk = parts.any { part -> part.any { ch -> ch.code in 0x4E00..0x9FFF } }
            val formatted = when {
                parts.isNotEmpty() -> parts.joinToString(if (hasCjk) "" else ", ")
                cleanLine != null -> cleanLine
                else -> cleanCountry
            }
            if (listOf(cleanCountry, cleanProvince, cleanCity, cleanDistrict, cleanStreet, cleanNeighborhood, formatted)
                    .all { it == null }
            ) {
                return null
            }
            return PlaceSummary(
                country = cleanCountry,
                province = cleanProvince,
                city = cleanCity,
                district = cleanDistrict,
                street = cleanStreet,
                neighborhood = cleanNeighborhood,
                formattedAddress = formatted,
            )
        }
    }
}

internal object DeviceLocationProtocol {
    fun okReply(
        latitude: Double,
        longitude: Double,
        accuracyMeters: Double,
        capturedAtIso: String,
        place: PlaceSummary? = null,
    ): String {
        val json = JSONObject()
            .put("status", "ok")
            .put("latitude", latitude)
            .put("longitude", longitude)
            .put("coordinate_system", "WGS84")
            .put("accuracy_meters", accuracyMeters.coerceAtLeast(0.0))
            .put("captured_at", capturedAtIso)
        place?.toJson()?.let { json.put("place", it) }
        return json.toString()
    }

    fun failureReply(status: String, canOpenSettings: Boolean, message: String): String =
        JSONObject()
            .put("status", status)
            .put("can_open_settings", canOpenSettings)
            .put("message", message)
            .toString()

    fun envelope(id: String, replyJson: String): String =
        JSONObject()
            .put("id", id)
            .put("reply", replyJson)
            .toString()

    fun candidateProviders(hasFinePermission: Boolean, sdkInt: Int): List<String> {
        val providers = mutableListOf<String>()
        if (sdkInt >= Build.VERSION_CODES.S) {
            providers.add(LocationManager.FUSED_PROVIDER)
        }
        providers.add(LocationManager.NETWORK_PROVIDER)
        // Android 12+ (API 31+) allows coarse-permission callers to query GPS_PROVIDER
        // and automatically coarsens the returned coordinates in system_server.
        if (hasFinePermission || sdkInt >= Build.VERSION_CODES.S) {
            providers.add(LocationManager.GPS_PROVIDER)
        }
        return providers
    }
}

/**
 * Exposes `window.__openseekMobileLocation` on the trusted console origin so
 * Cloud sessions running on Android can acquire device location via the system
 * [LocationManager] without requiring Google Play Services.
 */
internal class DeviceLocationBridge(
    private val activity: ComponentActivity,
    private val webView: WebView,
) {
    private data class RequestItem(
        val id: String,
        val accuracy: LocationAccuracy,
        val generation: Int,
        val reply: JavaScriptReplyProxy,
    )

    private val mainHandler = Handler(Looper.getMainLooper())
    private val queue = ArrayDeque<RequestItem>()
    private var active: RequestItem? = null
    private var activeListener: LocationListener? = null
    private var activeCancellation: CancellationSignal? = null
    private var activeTimeout: Runnable? = null
    private var documentGeneration = 0

    private val permissionLauncher =
        activity.registerForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) {
            val current = active ?: return@registerForActivityResult
            if (current.generation != documentGeneration || activity.isDestroyed) {
                active = null
                drainNext()
                return@registerForActivityResult
            }
            if (hasAnyLocationPermission()) {
                acquireLocation(current)
            } else {
                finishActive(
                    DeviceLocationProtocol.failureReply(
                        status = "denied",
                        canOpenSettings = true,
                        message = "Location permission was denied.",
                    )
                )
            }
        }

    init {
        activity.lifecycle.addObserver(LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_DESTROY) {
                cancelActiveUpdates()
                queue.clear()
                active = null
            }
        })
    }

    fun install() {
        if (!WebViewFeature.isFeatureSupported(WebViewFeature.DOCUMENT_START_SCRIPT)) return
        if (!WebViewFeature.isFeatureSupported(WebViewFeature.WEB_MESSAGE_LISTENER)) return
        val origins = setOf(ConsoleOrigin.ORIGIN)
        WebViewCompat.addDocumentStartJavaScript(webView, SCRIPT, origins)
        WebViewCompat.addWebMessageListener(webView, CHANNEL, origins) { _, message, sourceOrigin, isMainFrame, reply ->
            if (!isMainFrame) return@addWebMessageListener
            if (!ConsoleOrigin.contains(sourceOrigin.toString()) || !ConsoleOrigin.contains(webView.url)) {
                return@addWebMessageListener
            }
            val raw = message.data ?: return@addWebMessageListener
            val packet = runCatching { JSONObject(raw) }.getOrNull() ?: return@addWebMessageListener
            val id = packet.optString("id", "")
            if (id.isEmpty()) return@addWebMessageListener
            val accuracy = LocationAccuracy.parse(packet.optString("request", "{}"))
            queue.addLast(RequestItem(id = id, accuracy = accuracy, generation = documentGeneration, reply = reply))
            drainNext()
        }
    }

    fun documentReplaced() {
        documentGeneration += 1
        cancelActiveUpdates()
        active = null
        queue.clear()
    }

    private fun drainNext() {
        if (active != null || activity.isDestroyed) return
        while (queue.isNotEmpty()) {
            val next = queue.removeFirst()
            if (next.generation == documentGeneration) {
                active = next
                startRequest(next)
                return
            }
        }
    }

    private fun startRequest(item: RequestItem) {
        if (!isSystemLocationEnabled()) {
            finishActive(
                DeviceLocationProtocol.failureReply(
                    status = "location_disabled",
                    canOpenSettings = true,
                    message = "Device location services are turned off.",
                )
            )
            return
        }
        if (hasAnyLocationPermission()) {
            acquireLocation(item)
            return
        }
        if (!activity.lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED)) {
            finishActive(
                DeviceLocationProtocol.failureReply(
                    status = "unavailable",
                    canOpenSettings = false,
                    message = "App must be in the foreground to request location permission.",
                )
            )
            return
        }
        // Request FINE and COARSE together so Android 12+ always offers the native
        // Precise vs Approximate toggle rather than locking the app into coarse-only.
        val permissions = arrayOf(
            Manifest.permission.ACCESS_FINE_LOCATION,
            Manifest.permission.ACCESS_COARSE_LOCATION,
        )
        try {
            permissionLauncher.launch(permissions)
        } catch (_: IllegalStateException) {
            finishActive(
                DeviceLocationProtocol.failureReply(
                    status = "unavailable",
                    canOpenSettings = false,
                    message = "Could not open the system permission dialog.",
                )
            )
        }
    }

    @SuppressLint("MissingPermission")
    private fun acquireLocation(item: RequestItem) {
        val manager = activity.getSystemService(Context.LOCATION_SERVICE) as? LocationManager
        if (manager == null || !isSystemLocationEnabled(manager)) {
            finishActive(
                DeviceLocationProtocol.failureReply(
                    status = "location_disabled",
                    canOpenSettings = true,
                    message = "Device location services are turned off.",
                )
            )
            return
        }

        val hasFine = hasFineLocationPermission()
        val thresholdMeters = if (!hasFine || item.accuracy == LocationAccuracy.APPROXIMATE) 10_000f else 500f
        val providers = DeviceLocationProtocol.candidateProviders(hasFine, Build.VERSION.SDK_INT)
            .filter { provider -> runCatching { manager.isProviderEnabled(provider) }.getOrDefault(false) }

        val nowElapsedNs = SystemClock.elapsedRealtimeNanos()
        var bestCandidate: Location? = null
        for (provider in (providers + LocationManager.PASSIVE_PROVIDER).distinct()) {
            val cached = runCatching { manager.getLastKnownLocation(provider) }.getOrNull() ?: continue
            if (isFresh(cached, nowElapsedNs, MAX_CACHE_AGE_NS)) {
                bestCandidate = pickBetter(bestCandidate, cached)
            }
        }
        if (bestCandidate != null && (!bestCandidate!!.hasAccuracy() || bestCandidate!!.accuracy <= thresholdMeters)) {
            deliverLocation(item, bestCandidate!!)
            return
        }
        if (providers.isEmpty()) {
            if (bestCandidate != null) {
                deliverLocation(item, bestCandidate!!)
            } else {
                finishActive(
                    DeviceLocationProtocol.failureReply(
                        status = "location_disabled",
                        canOpenSettings = true,
                        message = "No enabled location provider is available on this device.",
                    )
                )
            }
            return
        }

        fun onFix(location: Location?) {
            if (location == null || active !== item) return
            if (!isFresh(location, SystemClock.elapsedRealtimeNanos(), MAX_LIVE_AGE_NS)) return
            bestCandidate = pickBetter(bestCandidate, location)
            if (!location.hasAccuracy() || location.accuracy <= thresholdMeters) {
                cancelActiveUpdates()
                deliverLocation(item, location)
            }
        }

        val listener = object : LocationListener {
            override fun onLocationChanged(location: Location) {
                onFix(location)
            }

            @Deprecated("Deprecated in Android API 29, retained for minSdk 26 compatibility")
            override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) = Unit
            override fun onProviderEnabled(provider: String) = Unit
            override fun onProviderDisabled(provider: String) = Unit
        }
        var registered = 0
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val signal = CancellationSignal()
            activeCancellation = signal
            val request = LocationRequest.Builder(0L)
                .setQuality(LocationRequest.QUALITY_HIGH_ACCURACY)
                .setMinUpdateDistanceMeters(0f)
                .setDurationMillis(FIX_TIMEOUT_MS)
                .build()
            val executor = ContextCompat.getMainExecutor(activity)
            for (provider in providers) {
                val pulled = runCatching {
                    manager.getCurrentLocation(provider, request, signal, executor) { loc ->
                        onFix(loc)
                    }
                }.isSuccess
                val subscribed = runCatching {
                    manager.requestLocationUpdates(provider, request, executor, listener)
                }.isSuccess
                if (pulled || subscribed) registered += 1
            }
        } else {
            for (provider in providers) {
                val ok = runCatching {
                    manager.requestLocationUpdates(provider, 0L, 0f, listener, Looper.getMainLooper())
                }.isSuccess
                if (ok) registered += 1
            }
        }
        if (registered == 0) {
            activeCancellation?.cancel()
            activeCancellation = null
            if (bestCandidate != null) {
                deliverLocation(item, bestCandidate!!)
            } else {
                finishActive(
                    DeviceLocationProtocol.failureReply(
                        status = "unavailable",
                        canOpenSettings = false,
                        message = "Unable to subscribe to system location updates.",
                    )
                )
            }
            return
        }

        activeListener = listener
        val timeout = Runnable {
            if (active !== item) return@Runnable
            cancelActiveUpdates()
            val fallback = bestCandidate
            if (fallback != null) {
                deliverLocation(item, fallback)
            } else {
                finishActive(
                    DeviceLocationProtocol.failureReply(
                        status = "timeout",
                        canOpenSettings = false,
                        message = "Timed out waiting for a GPS or network location fix.",
                    )
                )
            }
        }
        activeTimeout = timeout
        mainHandler.postDelayed(timeout, FIX_TIMEOUT_MS)
    }

    private fun deliverLocation(item: RequestItem, location: Location) {
        val lat = location.latitude
        val lng = location.longitude
        val accuracy = if (location.hasAccuracy()) location.accuracy.toDouble() else 0.0
        val capturedAt = Instant.ofEpochMilli(
            location.time.takeIf { it > 0L } ?: System.currentTimeMillis()
        ).toString()

        geocoderExecutor.execute {
            val place = reverseGeocode(lat, lng)
            val replyJson = DeviceLocationProtocol.okReply(
                latitude = lat,
                longitude = lng,
                accuracyMeters = accuracy,
                capturedAtIso = capturedAt,
                place = place,
            )
            mainHandler.post {
                if (active === item) {
                    finishActive(replyJson)
                }
            }
        }
    }

    private fun reverseGeocode(latitude: Double, longitude: Double): PlaceSummary? {
        if (!Geocoder.isPresent()) return null
        val future = reverseLookupExecutor.submit<PlaceSummary?> {
            @Suppress("DEPRECATION")
            val address = Geocoder(activity.applicationContext, Locale.getDefault())
                .getFromLocation(latitude, longitude, 1)
                ?.firstOrNull() ?: return@submit null
            val street = listOfNotNull(address.thoroughfare, address.subThoroughfare)
                .joinToString("")
                .ifEmpty { null }
            PlaceSummary.build(
                country = address.countryName,
                province = address.adminArea,
                city = address.locality ?: address.subAdminArea ?: address.adminArea,
                district = address.subLocality,
                street = street,
                neighborhood = address.featureName,
                addressLine = address.getAddressLine(0),
            )
        }
        return try {
            future.get(GEOCODE_TIMEOUT_MS, TimeUnit.MILLISECONDS)
        } catch (_: Exception) {
            future.cancel(true)
            null
        }
    }

    private fun finishActive(replyJson: String) {
        val settled = active ?: return
        active = null
        cancelActiveUpdates()
        if (settled.generation == documentGeneration && !activity.isDestroyed) {
            runCatching {
                settled.reply.postMessage(DeviceLocationProtocol.envelope(settled.id, replyJson))
            }
        }
        drainNext()
    }

    private fun cancelActiveUpdates() {
        activeTimeout?.let { mainHandler.removeCallbacks(it) }
        activeTimeout = null
        activeCancellation?.let { signal -> runCatching { signal.cancel() } }
        activeCancellation = null
        val listener = activeListener ?: return
        activeListener = null
        val manager = activity.getSystemService(Context.LOCATION_SERVICE) as? LocationManager ?: return
        runCatching { manager.removeUpdates(listener) }
    }

    private fun hasFineLocationPermission(): Boolean =
        ContextCompat.checkSelfPermission(activity, Manifest.permission.ACCESS_FINE_LOCATION) ==
            PackageManager.PERMISSION_GRANTED

    private fun hasAnyLocationPermission(): Boolean =
        hasFineLocationPermission() ||
            ContextCompat.checkSelfPermission(activity, Manifest.permission.ACCESS_COARSE_LOCATION) ==
            PackageManager.PERMISSION_GRANTED

    private fun isSystemLocationEnabled(
        manager: LocationManager? = activity.getSystemService(Context.LOCATION_SERVICE) as? LocationManager,
    ): Boolean {
        if (manager == null) return false
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            manager.isLocationEnabled
        } else {
            runCatching {
                manager.isProviderEnabled(LocationManager.GPS_PROVIDER) ||
                    manager.isProviderEnabled(LocationManager.NETWORK_PROVIDER)
            }.getOrDefault(false)
        }
    }

    private fun isFresh(location: Location, nowElapsedNs: Long, maxAgeNs: Long): Boolean {
        val fixNs = location.elapsedRealtimeNanos
        if (fixNs <= 0L) return true
        val ageNs = nowElapsedNs - fixNs
        return ageNs in -MAX_CLOCK_DRIFT_NS..maxAgeNs
    }

    private fun pickBetter(current: Location?, candidate: Location): Location {
        if (current == null) return candidate
        if (!candidate.hasAccuracy()) return current
        if (!current.hasAccuracy()) return candidate
        return if (candidate.accuracy <= current.accuracy) candidate else current
    }

    private companion object {
        const val CHANNEL = "openseekLocation"
        const val FIX_TIMEOUT_MS = 12_000L
        const val GEOCODE_TIMEOUT_MS = 3_000L
        const val MAX_CACHE_AGE_NS = 180_000_000_000L
        const val MAX_LIVE_AGE_NS = 120_000_000_000L
        const val MAX_CLOCK_DRIFT_NS = 5_000_000_000L

        val geocoderExecutor = Executors.newSingleThreadExecutor()
        val reverseLookupExecutor = Executors.newCachedThreadPool()

        val SCRIPT = """
            (() => {
              const isConsole = location.origin === '${ConsoleOrigin.ORIGIN}' &&
                (/^\/(cloud(?:\/|$)|device\/)/.test(location.pathname) ||
                  location.pathname.startsWith('${ConsoleOrigin.FRONTEND_PATH}'));
              if (!isConsole) return;
              const channel = window.$CHANNEL;
              if (!channel || typeof channel.postMessage !== 'function') return;
              const pending = new Map();
              channel.onmessage = event => {
                try {
                  const packet = JSON.parse(event.data);
                  const resolve = pending.get(packet.id);
                  if (resolve) {
                    pending.delete(packet.id);
                    resolve(packet.reply);
                  }
                } catch (_) {}
              };
              Object.defineProperty(window, '__openseekMobileLocation', {
                configurable: false,
                enumerable: false,
                writable: false,
                value: Object.freeze({
                  getCurrent(requestJson) {
                    const id = crypto.randomUUID();
                    return new Promise(resolve => {
                      pending.set(id, resolve);
                      channel.postMessage(JSON.stringify({
                        id,
                        request: typeof requestJson === 'string' ? requestJson : JSON.stringify(requestJson ?? {}),
                      }));
                    });
                  },
                }),
              });
            })();
        """.trimIndent()
    }
}
