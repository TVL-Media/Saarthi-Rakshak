package com.sarthirakshak.app.engine

import org.json.JSONObject

/**
 * The three journey checks, decided on the phone (plan 4.6):
 * stopped (moved < 50 m in N minutes, not near the destination; GPS drift indoors does not count as
 * moving), off route (> N metres from the
 * route for 2 points in a row), late (N minutes past the arrival time and not arrived).
 */
class JourneyWatch(private val cfg: JSONObject) {
    private val route = cfg.optString("route").takeIf { it.isNotEmpty() && it != "null" }?.let { Geo.decodePolyline(it) } ?: emptyList()
    private val destLat = cfg.getDouble("destLat")
    private val destLng = cfg.getDouble("destLng")
    private val arriveBy = cfg.getLong("arriveBy")
    private val stoppedMs = cfg.optDouble("stoppedMinutes", 5.0) * 60_000
    private val offRouteM = cfg.optDouble("offRouteMetres", 500.0)
    private val lateMs = cfg.optDouble("lateMinutes", 15.0) * 60_000

    private class Fix(val time: Long, val lat: Double, val lng: Double, val accuracyM: Double)

    private val recent = ArrayDeque<Fix>()

    /** Where the user stopped (lat, lng, radius); null while moving. */
    private var stoppedAt: Triple<Double, Double, Double>? = null
    private var offRouteCount = 0

    /** on_route, stopped, off_route or late (for the Journey on screen). */
    var status = "on_route"
        private set

    /** Returns a reason to raise a check-in for this point, or null. */
    fun onPoint(time: Long, lat: Double, lng: Double, accuracyM: Double = 0.0): String? {
        recent.addLast(Fix(time, lat, lng, accuracyM))
        // Keeps the last N minutes, plus the one point before them (so a gap is seen as a gap).
        while (recent.size > 2 && recent[1].time <= time - stoppedMs) recent.removeFirst()
        updateStopped(time)
        val stopped = stoppedAt != null
        // While stopped, measured from the stopping place: one GPS jump must not change the status.
        val nearDestination = Geo.distanceM(stoppedAt?.first ?: lat, stoppedAt?.second ?: lng, destLat, destLng) < 200

        // Off route: 2 points in a row (GPS jumps alone don't count).
        if (route.size >= 2 && Geo.distanceToRouteM(lat, lng, route) > offRouteM) offRouteCount++ else offRouteCount = 0
        val offRoute = offRouteCount >= 2

        val late = !nearDestination && time > arriveBy + lateMs

        status = when {
            late -> "late"
            offRoute -> "off_route"
            stopped && !nearDestination -> "stopped"
            else -> "on_route"
        }
        return if (status == "on_route") null else status
    }

    /**
     * A phone lying still indoors "moves" 50 m and more by itself. So single points never decide:
     * stopping needs most points of the last N minutes around one place and no progress from the
     * first third to the last; going on needs every point of the last minute away
     * (30 seconds when already far).
     */
    private fun updateStopped(time: Long) {
        val at = stoppedAt
        if (at != null) {
            // How long every point has been away from the stopping place, up to now.
            val points = recent.takeLastWhile { Geo.distanceM(it.lat, it.lng, at.first, at.second) > at.third + 25 }
            if (points.size < 2) return
            val awayMs = time - points.first().time
            val far = Geo.distanceM(points.last().lat, points.last().lng, at.first, at.second) > FAR_M
            if (awayMs >= LEAVE_MS || (far && awayMs >= LEAVE_FAR_MS)) {
                stoppedAt = null
                recent.clear()
                recent.addAll(points)
            }
            return
        }
        if (recent.first().time > time - stoppedMs) return // not watched for N minutes yet
        val lat = median(recent.map { it.lat })
        val lng = median(recent.map { it.lng })
        val radius = median(recent.map { it.accuracyM }).coerceIn(50.0, 100.0)
        val third = maxOf(1, recent.size / 3)
        val from = recent.take(third)
        val to = recent.takeLast(third)
        val progress = Geo.distanceM(
            median(from.map { it.lat }), median(from.map { it.lng }),
            median(to.map { it.lat }), median(to.map { it.lng }),
        )
        val around = recent.count { Geo.distanceM(it.lat, it.lng, lat, lng) <= radius }
        if (progress < radius && around >= recent.size * 0.7) stoppedAt = Triple(lat, lng, radius)
    }

    private fun median(values: List<Double>): Double {
        val s = values.sorted()
        val m = s.size / 2
        return if (s.size % 2 == 1) s[m] else (s[m - 1] + s[m]) / 2
    }

    companion object {
        /** After "I'm fine" the same question waits this long (owner, 17 Dec 2026). */
        const val FINE_MS = 10 * 60_000L

        private const val LEAVE_MS = 60_000L
        private const val LEAVE_FAR_MS = 30_000L
        private const val FAR_M = 250.0

        /**
         * After an unanswered check-in the same question waits this long: the "stopped too long"
         * time, at least 5 minutes. Without it an unanswered one came back every 2 minutes.
         */
        fun askAgainMs(cfg: JSONObject): Long = maxOf(5 * 60_000L, (cfg.optDouble("stoppedMinutes", 5.0) * 60_000).toLong())
    }
}
