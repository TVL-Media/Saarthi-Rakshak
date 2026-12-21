package com.sarthirakshak.app.engine

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class JourneyWatchTest {
    @Test fun `the same check-in waits at least 5 minutes before it comes again`() {
        assertEquals(5 * 60_000L, JourneyWatch.askAgainMs(JSONObject().put("stoppedMinutes", 3)))
        assertEquals(8 * 60_000L, JourneyWatch.askAgainMs(JSONObject().put("stoppedMinutes", 8)))
    }

    // A straight route going north from Sector 62, Noida, about 5.5 km long.
    private val start = Pair(28.6280, 77.3649)
    private val route = encode(listOf(start, Pair(28.6780, 77.3649)))
    private val minute = 60_000L

    private fun watch(arriveBy: Long = 10 * 60 * minute) = JourneyWatch(JSONObject().apply {
        put("destLat", 28.6780)
        put("destLng", 77.3649)
        put("arriveBy", arriveBy)
        put("route", route)
        put("stoppedMinutes", 3)
        put("offRouteMetres", 500)
        put("lateMinutes", 15)
    })

    @Test
    fun movingAlongTheRouteIsOnRoute() {
        val w = watch()
        for (i in 0..10) {
            assertNull(w.onPoint(i * 30_000L, start.first + i * 0.001, start.second))
        }
        assertEquals("on_route", w.status)
    }

    @Test
    fun stoppedAfterThreeMinutesStillButNotBefore() {
        val w = watch()
        assertNull(w.onPoint(0, start.first, start.second))
        assertNull(w.onPoint(2 * minute, start.first + 0.0001, start.second))
        assertEquals("stopped", w.onPoint(3 * minute + 5_000, start.first, start.second + 0.0001))
    }

    /** Metres north / east of the start. */
    private fun at(w: JourneyWatch, time: Long, north: Double, east: Double, accuracy: Double = 20.0) =
        w.onPoint(time, start.first + north / 111_195, start.second + east / (111_195 * Math.cos(Math.toRadians(start.first))), accuracy)

    @Test
    fun gpsDriftWhileStillStaysStopped() {
        for (seed in 1..50) {
            val r = java.util.Random(seed.toLong())
            val w = watch()
            for (i in 0..250) { // about 30 minutes, a point every 7 s
                val jump = if (r.nextInt(12) == 0) 150.0 else 0.0 // now and then a big jump
                at(w, i * 7_000L, r.nextGaussian() * 20 + jump, r.nextGaussian() * 20)
                // May be seen up to a minute later than 3 minutes, but never changes back.
                if (i * 7_000L < 3 * minute) assertEquals("on_route", w.status)
                if (i * 7_000L > 4 * minute) assertEquals("seed $seed, point $i", "stopped", w.status)
            }
        }
    }

    @Test
    fun aLongerGpsJumpWhileStillStaysStopped() {
        val w = watch()
        for (i in 0..100) {
            at(w, i * 7_000L, if (i in 50..56) 150.0 else 0.0, 0.0) // 45 seconds away, then back
            if (i > 30) assertEquals("point $i", "stopped", w.status)
        }
    }

    @Test
    fun walkingAwayAfterAStopIsOnRouteAgain() {
        val w = watch()
        for (i in 0..40) at(w, i * 7_000L, 0.0, 0.0)
        for (i in 1..25) at(w, (40 + i) * 7_000L, i * 8.0, 0.0)
        assertEquals("on_route", w.status)
        for (i in 26..80) {
            at(w, (40 + i) * 7_000L, i * 8.0, 0.0)
            assertEquals("point $i", "on_route", w.status)
        }
    }

    @Test
    fun walkingIsNeverStopped() {
        val r = java.util.Random(7)
        val w = watch()
        for (i in 0..200) {
            at(w, i * 7_000L, i * 7.0 + r.nextGaussian() * 10, r.nextGaussian() * 10) // 1 m/s
            assertEquals("point $i", "on_route", w.status)
        }
    }

    @Test
    fun drivingOnAfterAStopIsOnRouteAgain() {
        val w = watch()
        for (i in 0..40) at(w, i * 7_000L, 0.0, 0.0)
        assertEquals("stopped", w.status)
        for (i in 1..10) at(w, (40 + i) * 7_000L, i * 60.0, 0.0)
        assertEquals("on_route", w.status)
    }

    @Test
    fun aGapWithoutLocationIsNotAStop() {
        val w = watch()
        at(w, 0, 0.0, 0.0)
        at(w, 10 * minute, 2_000.0, 0.0) // out of a tunnel, 2 km on
        assertEquals("on_route", w.status)
    }

    @Test
    fun offRouteNeedsTwoPointsInARow() {
        val w = watch()
        val farLng = start.second + 0.01 // about 1 km east of the route
        assertNull(w.onPoint(0, start.first, farLng)) // a GPS jump alone does not count
        assertNull(w.onPoint(10_000, start.first + 0.001, start.second)) // back on route
        assertNull(w.onPoint(20_000, start.first + 0.002, farLng))
        assertEquals("off_route", w.onPoint(30_000, start.first + 0.003, farLng))
    }

    @Test
    fun lateFifteenMinutesAfterTheArrivalTime() {
        val w = watch(arriveBy = 20 * minute)
        assertNull(w.onPoint(34 * minute, start.first + 0.001, start.second))
        assertEquals("late", w.onPoint(35 * minute + 1, start.first + 0.002, start.second))
    }

    @Test
    fun nothingNearTheDestination() {
        val w = watch(arriveBy = 0)
        assertNull(w.onPoint(60 * minute, 28.6779, 77.3649))
        assertNull(w.onPoint(70 * minute, 28.6779, 77.3649))
    }

    @Test
    fun distanceToRoute() {
        val pts = Geo.decodePolyline(route)
        assertEquals(2, pts.size)
        val d = Geo.distanceToRouteM(28.65, 77.3649 + 0.0102, pts) // ~1 km east
        assertTrue("was $d", d in 950.0..1050.0)
        assertTrue(Geo.distanceToRouteM(28.65, 77.3649, pts) < 1.0)
    }

    @Test
    fun decodesGoogleExample() {
        val pts = Geo.decodePolyline("_p~iF~ps|U_ulLnnqC_mqNvxq`@")
        assertEquals(3, pts.size)
        assertEquals(38.5, pts[0].first, 1e-6)
        assertEquals(-126.453, pts[2].second, 1e-6)
    }

    private fun encode(points: List<Pair<Double, Double>>): String {
        val sb = StringBuilder()
        var lastLat = 0L
        var lastLng = 0L
        for ((lat, lng) in points) {
            val la = Math.round(lat * 1e5)
            val ln = Math.round(lng * 1e5)
            enc(la - lastLat, sb)
            enc(ln - lastLng, sb)
            lastLat = la
            lastLng = ln
        }
        return sb.toString()
    }

    private fun enc(v: Long, sb: StringBuilder) {
        var x = if (v < 0) (v shl 1).inv() else v shl 1
        while (x >= 0x20) {
            sb.append(((0x20 or (x and 0x1f).toInt()) + 63).toChar())
            x = x shr 5
        }
        sb.append((x + 63).toInt().toChar())
    }
}
