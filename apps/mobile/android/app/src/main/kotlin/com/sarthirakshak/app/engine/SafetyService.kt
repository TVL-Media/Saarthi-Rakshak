package com.sarthirakshak.app.engine

import android.Manifest
import android.annotation.SuppressLint
import com.sarthirakshak.app.MainActivity
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.location.Location
import android.media.AudioManager
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.BatteryManager
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.IBinder
import android.os.PowerManager
import android.util.Log
import com.google.android.gms.location.FusedLocationProviderClient
import com.google.android.gms.location.LocationCallback
import com.google.android.gms.location.LocationRequest
import com.google.android.gms.location.LocationResult
import com.google.android.gms.location.LocationServices
import com.google.android.gms.location.Priority
import java.io.File
import java.io.IOException
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import java.util.UUID
import org.json.JSONArray
import org.json.JSONObject

/**
 * The safety engine: a foreground service that keeps working with the screen off, the app closed
 * or no internet. During an SOS it acts first on the phone (location, audio, SIM SMS), then tells
 * the server; during a journey it tracks and runs the check-ins. Everything for the server goes
 * through the [Outbox], so nothing is lost offline.
 */
class SafetyService : Service() {
    private lateinit var store: Store
    private lateinit var outbox: Outbox
    private lateinit var api: Api
    private lateinit var thread: HandlerThread
    private lateinit var handler: Handler

    /** Clips and photos go up on their own thread: a slow or broken file storage must never hold up an SOS or "I'm safe". */
    private lateinit var uploadThread: HandlerThread
    private lateinit var uploadHandler: Handler
    @Volatile private var uploading = false
    private lateinit var fused: FusedLocationProviderClient
    private lateinit var audio: AudioClips
    private lateinit var clips: LocalClips
    private lateinit var camera: SosCamera
    private var takingPhotos = false
    private var wakeLock: PowerManager.WakeLock? = null

    private lateinit var detectors: Detectors
    private var lastDailyFlush = 0L
    private var lastDailyPointAt = 0L
    private var dailyTickSet = false
    private var voicePaused = false
    private var voicePausedSince = 0L
    private var voiceWarned = false
    private var voiceKey = ""

    /** Android refused the microphone in the background (e.g. after a restart): only opening the app helps. */
    private var voiceRefused = false

    private var watch: JourneyWatch? = null
    private var lastFix: Location? = null
    private var online = true
    private var locationOff = false
    private var trackingIntervalMs = 0L
    private var flushing = false

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        running = true
        Alerts.channels(this)
        store = Store(this)
        outbox = Outbox(this)
        api = Api(store)
        thread = HandlerThread("safety-engine").apply { start() }
        handler = Handler(thread.looper)
        uploadThread = HandlerThread("safety-uploads").apply { start() }
        uploadHandler = Handler(uploadThread.looper)
        fused = LocationServices.getFusedLocationProviderClient(this)
        clips = LocalClips(this)
        store.userId?.let { clips.adopt(it) }
        clips.cleanup()
        detectors = Detectors(this, handler) { trigger, extras -> onDetected(trigger, extras) }
        camera = SosCamera(this)
        audio = AudioClips(this, { clips.dir(store.clipOwner) }) { clipId, file, recordedAt, seconds ->
            val sosId = store.sos?.optString("sosId") ?: return@AudioClips
            // Kept on the phone so the user can listen to it in the app (also if the upload fails).
            clips.save(file, sosId, recordedAt, seconds)
            outbox.add("clip", JSONObject().apply {
                put("sosId", store.sos?.let { serverSosId(it) } ?: sosId)
                put("clipId", clipId)
                put("owner", store.clipOwner ?: "")
                put("path", file.absolutePath)
                put("recordedAt", recordedAt)
                put("seconds", seconds)
            })
            handler.post { flush() }
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        goForeground()
        val action = intent?.action ?: ACTION_RESUME
        val extras = intent?.extras
        handler.post {
            try {
                when (action) {
                    ACTION_START_SOS -> startSos(extras?.getString("args") ?: "{}")
                    ACTION_END_SOS -> endSos(extras?.getString("sosId"))
                    ACTION_CANCEL_COUNTDOWN -> cancelCountdown()
                    ACTION_SOS_PHOTOS -> {
                        // From the SOS screen: the button, or the screen opened (then only if there
                        // are none yet, e.g. the camera was just allowed or refused in the background).
                        val sos = store.sos
                        val manual = extras?.getString("manual") == "true"
                        if (sos != null && (manual || photoPairs(sos.getString("sosId")) == 0)) takePhotos(manual)
                    }
                    ACTION_SEND_SOS_PHOTOS -> sendPhotosToGuardians(extras?.getString("paths") ?: "[]")
                    ACTION_START_JOURNEY -> startJourney(extras?.getString("args") ?: "{}")
                    ACTION_STOP_JOURNEY -> stopJourney()
                    ACTION_CHECKIN_ANSWER -> checkinAnswered(extras?.getString("args") ?: "{}")
                    ACTION_CONFIG, ACTION_ACTIVITY -> applyConfig()
                    ACTION_DAILY_SEND -> {
                        flushDaily(force = true)
                        emitState()
                    }
                    else -> resume()
                }
            } catch (e: Exception) {
                Log.e(TAG, "Engine action $action failed", e)
            }
        }
        return START_STICKY
    }

    /** The app was swiped away from recents: the SOS / journey goes on, so its notification must stay. */
    override fun onTaskRemoved(rootIntent: Intent?) {
        if (store.sos != null || store.journey != null) goForeground()
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        running = false
        handler.removeCallbacksAndMessages(null)
        fused.removeLocationUpdates(locationCallback)
        audio.stop()
        detectors.stop()
        VoiceSos.stop()
        Alerts.stopAlarm()
        wakeLock?.let { if (it.isHeld) it.release() }
        thread.quitSafely()
        uploadThread.quitSafely()
        super.onDestroy()
    }

    // ---- SOS --------------------------------------------------------------------------------------

    private fun startSos(argsJson: String) {
        val args = JSONObject(argsJson)
        val sosId = args.getString("sosId")
        if (store.sos != null) {
            emitState()
            return // never a second SOS
        }
        val sos = JSONObject().apply {
            put("sosId", sosId)
            put("trigger", args.optString("trigger", "button"))
            put("startedAt", args.optLong("startedAt", System.currentTimeMillis()))
            if (!args.isNull("journeyId") && args.optString("journeyId").isNotEmpty()) put("journeyId", args.getString("journeyId"))
            put("sentToServer", false)
            put("simSmsSentTo", JSONArray())
            put("simDone", false)
        }
        store.sos = sos
        Alerts.clearDetection(this)
        // The microphone goes to the SOS recorder; no new detections during an SOS.
        VoiceSos.stop()
        Alerts.clearVoicePaused(this)
        detectors.stop()
        outbox.add("sos_start", JSONObject().put("sosId", sosId))
        acquireWakeLock()
        goForeground()
        startTracking()
        if (batteryPct() >= 5) audio.start()
        // If the recorder refused at once, try again shortly (the microphone part of the
        // foreground service can take a moment); the heartbeat keeps retrying after that.
        handler.postDelayed({
            if (store.sos?.optString("sosId") == sosId && !audio.recording && audio.allowed()) {
                goForeground()
                audio.start()
                emitState()
            }
        }, 3_000L)
        updateNotification()
        schedulePhotos()
        flush()
        // No answer from the server in time → SMS from the phone's own SIM.
        val waitS = args.optInt("simFallbackSeconds", 10)
        handler.postDelayed({ simFallback(sosId) }, waitS * 1000L)
        scheduleTicks()
        emitState()
    }

    /**
     * The id the server uses for this SOS. Normally our own; when an earlier SOS was still active
     * there, the server continues that one, and points and "I'm safe" must name it.
     */
    private fun serverSosId(sos: JSONObject): String = sos.optString("serverSosId").ifEmpty { sos.getString("sosId") }

    private fun endSos(sosId: String?) {
        val sos = store.sos ?: return emitState()
        if (sosId != null && sos.optString("sosId") != sosId) return
        audio.stop()
        outbox.add("sos_end", JSONObject().put("sosId", serverSosId(sos)))
        store.sos = null
        releaseWakeLock()
        if (needsTracking()) startTracking() else stopTracking()
        applyConfig()
        flush()
        emitState()
        stopIfIdle()
    }

    // ---- SOS photos -------------------------------------------------------------------------------

    /** Kept on the phone (private storage) so the user can see them in History. The app reads the same folder. */
    private fun photoDir(sosId: String) = File(filesDir, "sos_media/${store.userId ?: "none"}/$sosId")

    private fun photoPairs(sosId: String): Int {
        val names = photoDir(sosId).list { _, n -> n.endsWith(".jpg") } ?: return 0
        return maxOf(names.count { it.startsWith("back_") }, names.count { it.startsWith("front_") })
    }

    /** A pair at the start of the SOS, then one every minute until the set number of pairs. */
    private fun schedulePhotos() {
        handler.removeCallbacks(photoTick)
        val sos = store.sos ?: return
        handler.postDelayed(photoTick, if (photoPairs(sos.getString("sosId")) == 0) 1_000L else PHOTO_EVERY_MS)
    }

    private val photoTick = object : Runnable {
        override fun run() {
            val sos = store.sos ?: return
            if (photoPairs(sos.getString("sosId")) >= maxPhotoPairs()) return
            takePhotos()
            handler.postDelayed(this, PHOTO_EVERY_MS)
        }
    }

    private fun maxPhotoPairs() = store.triggers.optInt("photoPairsMax", 3)

    private fun photosOn() = store.triggers.optBoolean("featurePhotos", false) && camera.allowed()

    /**
     * Takes a back + front pair and keeps it on this phone only. Nothing goes to the guardians until the
     * user picks photos and taps Send ([sendPhotosToGuardians]). The automatic pairs stop at the set
     * number; the button may take [MANUAL_EXTRA_PAIRS] more.
     */
    private fun takePhotos(manual: Boolean = false) {
        val sos = store.sos ?: return
        val sosId = sos.getString("sosId")
        val max = maxPhotoPairs() + if (manual) MANUAL_EXTRA_PAIRS else 0
        if (takingPhotos || !photosOn() || batteryPct() < 5 || photoPairs(sosId) >= max) return
        takingPhotos = true
        goForeground() // adds the camera to the service, if Android allows it now
        val dir = photoDir(sosId).apply { mkdirs() }
        camera.takePair(
            onPhoto = { side, jpeg ->
                val id = UUID.randomUUID().toString()
                val file = File(dir, "${side}_$id.jpg")
                val part = File(dir, "$id.part") // the app never sees a half-written photo
                part.writeBytes(jpeg)
                part.renameTo(file)
            },
            onDone = {
                handler.post { takingPhotos = false }
            },
        )
    }

    /**
     * The user chose these photos of the running SOS for the guardians' live page. Each is queued once
     * (a ".queued" mark beside it); the upload keeps retrying like the audio clips.
     */
    private fun sendPhotosToGuardians(pathsJson: String) {
        val sos = store.sos ?: return
        val dir = photoDir(sos.getString("sosId")).canonicalFile
        val paths = try { JSONArray(pathsJson) } catch (e: Exception) { JSONArray() }
        for (i in 0 until paths.length()) {
            val file = File(paths.optString(i)).canonicalFile
            val name = file.name
            if (file.parentFile != dir || !name.endsWith(".jpg") || !file.exists()) continue
            if (File("${file.path}.sent").exists() || File("${file.path}.queued").exists()) continue
            File("${file.path}.queued").writeText("1")
            outbox.add("photo", JSONObject().apply {
                put("sosId", serverSosId(sos))
                put("photoId", name.substringAfter('_').removeSuffix(".jpg"))
                put("camera", if (name.startsWith("front_")) "front" else "back")
                put("path", file.absolutePath)
                put("recordedAt", file.lastModified())
            })
        }
        flush()
    }

    private fun sendPhoto(item: Outbox.Item): List<Long> {
        val b = item.body
        val file = File(b.getString("path"))
        if (!file.exists() || file.length() > MAX_PHOTO_BYTES) { // moved to the vault, or too big to send
            File("${file.path}.queued").delete()
            return listOf(item.id)
        }
        val sosId = b.getString("sosId")
        val bytes = file.readBytes()
        val link = api.call("POST", "/v1/sos/$sosId/photo-upload", JSONObject().put("photoId", b.getString("photoId")).put("sizeBytes", bytes.size))
        if (!link.ok) {
            check(link, "photo link")
            File("${file.path}.queued").delete()
            return listOf(item.id) // refused for good (e.g. the SOS has ended); the photo stays on the phone
        }
        val headers = HashMap<String, String>()
        val h = link.json.getJSONObject("headers")
        h.keys().forEach { headers[it] = h.getString(it) }
        if (api.put(link.json.getString("uploadUrl"), headers, bytes) !in 200..299) throw StopFlush()
        val saved = api.call("POST", "/v1/sos/$sosId/photos", JSONObject().apply {
            put("photoId", b.getString("photoId"))
            put("camera", b.getString("camera"))
            put("takenAt", iso(b.getLong("recordedAt")))
        })
        check(saved, "photo")
        if (saved.ok && file.exists()) File("${file.path}.sent").writeText("1")
        File("${file.path}.queued").delete()
        return listOf(item.id)
    }

    private fun simFallback(sosId: String) {
        val sos = store.sos ?: return
        if (sos.optString("sosId") != sosId || sos.optBoolean("sentToServer") || sos.optBoolean("simDone")) return
        val fix = lastFix
        val where = if (fix != null) "Last location: https://maps.google.com/?q=${"%.6f".format(Locale.US, fix.latitude)},${"%.6f".format(Locale.US, fix.longitude)}"
        else "Location not available."
        val text = "SOS from ${store.userName}. $where Call 112 if needed. - Sarthi Rakshak"
        val guardians = store.guardians
        val reached = JSONArray()
        val numbers = ArrayList<String>()
        for (i in 0 until guardians.length()) {
            val g = guardians.getJSONObject(i)
            if (g.optString("status") == "declined") continue
            val phone = g.optString("phone").takeIf { it.isNotEmpty() } ?: continue
            numbers.add(phone)
            if (SimSms.allowed(this) && SimSms.send(this, phone, text)) reached.put(g.getString("id"))
        }
        if (!SimSms.allowed(this) && numbers.isNotEmpty()) Alerts.sendSmsYourself(this, numbers, text)
        sos.put("simSmsSentTo", reached)
        sos.put("simDone", true)
        store.sos = sos
        emitState()
    }

    // ---- Journey ----------------------------------------------------------------------------------

    private fun startJourney(argsJson: String) {
        val cfg = JSONObject(argsJson).apply {
            put("pausedUntil", 0L)
            put("quiet", JSONObject())
        }
        store.journey = cfg
        watch = JourneyWatch(cfg)
        startTracking()
        scheduleTicks()
        applyConfig()
        emitState()
    }

    private fun stopJourney() {
        store.journey = null
        watch = null
        Alerts.clearCheckin(this)
        if (needsTracking()) startTracking() else stopTracking()
        applyConfig()
        emitState()
        stopIfIdle()
    }

    private fun maybeCheckin(fix: Location) {
        val j = store.journey ?: return
        if (store.sos != null) return // no check-ins during an SOS
        val w = watch ?: JourneyWatch(j).also { watch = it }
        val reason = w.onPoint(fix.time, fix.latitude, fix.longitude, if (fix.hasAccuracy()) fix.accuracy.toDouble() else 0.0) ?: return
        val now = System.currentTimeMillis()
        if (j.optLong("pausedUntil") > now) return
        // After its reply time an old one no longer counts, also if the phone closed the app meanwhile
        // (the timer below is lost then, and no check-in would ever come again).
        if (j.optString("pendingCheckinId").isNotEmpty() && j.optLong("pendingUntil") > now) return
        if (j.optJSONObject("quiet")?.optLong(reason, 0L) ?: 0L > now) return

        val checkinId = UUID.randomUUID().toString()
        val journeyId = j.getString("journeyId")
        val waitMs = (j.optDouble("replyWaitMinutes", 2.0) * 60_000).toLong()
        j.put("pendingCheckinId", checkinId)
        j.put("pendingUntil", now + waitMs)
        j.put("pendingReason", reason)
        // Not answered in time: the guardians are told then, and the same question waits before it comes again.
        val quiet = j.optJSONObject("quiet") ?: JSONObject().also { j.put("quiet", it) }
        quiet.put(reason, now + waitMs + JourneyWatch.askAgainMs(j))
        store.journey = j
        outbox.add("checkin", JSONObject().apply {
            put("journeyId", journeyId)
            put("id", checkinId)
            put("reason", reason)
        })
        flush()
        val extras = mapOf("checkinId" to checkinId, "reason" to reason, "journeyId" to journeyId)
        Alerts.checkin(this, reason, extras)
        EngineBus.emit("checkin", extras)
        // After the reply time the server alerts the guardians; stop the alarm then.
        handler.postDelayed({
            val cur = store.journey
            if (cur != null && cur.optString("pendingCheckinId") == checkinId) {
                cur.remove("pendingCheckinId")
                cur.remove("pendingReason")
                store.journey = cur
                Alerts.clearCheckin(this)
            }
        }, waitMs)
    }

    private fun checkinAnswered(argsJson: String) {
        val a = JSONObject(argsJson)
        Alerts.clearCheckin(this)
        val j = store.journey ?: return
        val now = System.currentTimeMillis()
        when (a.optString("answer")) {
            "fine" -> j.getJSONObject("quiet").put(a.optString("reason"), now + JourneyWatch.FINE_MS)
            "traffic_pause" -> j.put("pausedUntil", now + a.optInt("pauseMinutes", 10) * 60_000L)
        }
        j.remove("pendingCheckinId")
        j.remove("pendingReason")
        store.journey = j
        emitState()
    }

    // ---- Location ---------------------------------------------------------------------------------

    private val locationCallback = object : LocationCallback() {
        override fun onLocationResult(result: LocationResult) {
            for (fix in result.locations) onFix(fix)
        }
    }

    private fun onFix(fix: Location) {
        lastFix = fix
        detectors.onSpeed(fix.time, if (fix.hasSpeed()) fix.speed else null)
        val sos = store.sos
        val journey = store.journey
        if (sos == null && journey == null) {
            if (dailyActive()) addDailyPoint(fix) else if (store.dailyOn) startOrStopDaily()
            return
        }
        // The timeline shows the whole day, journeys and SOS too.
        if (dailyActive()) addDailyPoint(fix)
        outbox.add("point", JSONObject().apply {
            put("clientPointId", UUID.randomUUID().toString())
            sos?.let { put("sosId", serverSosId(it)) }
            journey?.let { put("journeyId", it.getString("journeyId")) }
            put("lat", fix.latitude)
            put("lng", fix.longitude)
            if (fix.hasAccuracy()) put("accuracyM", fix.accuracy.toDouble().coerceIn(0.0, 100_000.0))
            put("batteryPct", batteryPct())
            put("network", network())
            put("recordedAt", iso(fix.time))
        })
        maybeCheckin(fix)
        if (batteryPct() < 5) audio.stop()
        // Battery under 15 %: location every 15 s instead of every few seconds.
        val wanted = intervalMs()
        if (wanted != trackingIntervalMs) startTracking()
        emitState()
    }

    // ---- Phase 2: full-day location, detection, voice ---------------------------------------------

    /** Full-day location is on, not paused, and the battery is fine (or charging). */
    private fun dailyActive(): Boolean {
        val d = store.daily
        if (!d.optBoolean("enabled", false)) return false
        if (d.optLong("pausedUntil", 0L) > System.currentTimeMillis()) return false
        // "All the time" is a separate permission only from Android 10.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q &&
            checkSelfPermission(Manifest.permission.ACCESS_BACKGROUND_LOCATION) != PackageManager.PERMISSION_GRANTED) return false
        val pausePct = d.optInt("batteryPausePct", 20)
        return batteryPct() >= pausePct || charging()
    }

    private fun charging(): Boolean {
        val bm = getSystemService(Context.BATTERY_SERVICE) as BatteryManager
        return bm.isCharging
    }

    private fun needsTracking() = store.sos != null || store.journey != null || dailyActive()

    private fun startOrStopDaily() {
        if (needsTracking()) {
            if (trackingIntervalMs != intervalMs()) startTracking()
        } else {
            stopTracking()
        }
        // Also while it waits (location not allowed all the time yet, battery low, paused): the tick
        // checks again, so it starts by itself once nothing is in the way.
        if (store.dailyOn) scheduleDailyTick()
    }

    private fun addDailyPoint(fix: Location) {
        // An SOS or journey gives a point every few seconds; the timeline needs far fewer.
        if ((store.sos != null || store.journey != null) && fix.time - lastDailyPointAt < DAILY_POINT_BUSY_MS) return
        lastDailyPointAt = fix.time
        outbox.add("daily", JSONObject().apply {
            put("clientPointId", UUID.randomUUID().toString())
            put("lat", fix.latitude)
            put("lng", fix.longitude)
            if (fix.hasAccuracy()) put("accuracyM", fix.accuracy.toDouble().coerceIn(0.0, 100_000.0))
            put("batteryPct", batteryPct())
            put("recordedAt", iso(fix.time))
            put("activity", store.activity)
        })
        // The interval follows the activity (still / walking / vehicle) and the battery.
        if (intervalMs() != trackingIntervalMs) startTracking()
        // Sent from here when due: the tick's clock stands still while the phone sleeps.
        if (store.sos == null && store.journey == null) flushDaily()
    }

    /** Never moves a tick that is already set: frequent changes (still / walking) must not put it off. */
    private fun scheduleDailyTick() {
        if (dailyTickSet) return
        dailyTickSet = true
        handler.postDelayed(dailyTick, DAILY_FLUSH_MS)
    }

    private val dailyTick = object : Runnable {
        override fun run() {
            dailyTickSet = false
            flushDaily(force = true)
            startOrStopDaily() // sets the next tick while it is on
            emitState()
            if (!store.dailyOn) stopIfIdle()
        }
    }

    /** Sends full-day points in batches (every few minutes; at once during an SOS or journey). */
    private fun flushDaily(force: Boolean = false) {
        val now = System.currentTimeMillis()
        if (!force && store.sos == null && store.journey == null && now - lastDailyFlush < DAILY_FLUSH_MS) return
        outbox.pruneDaily(now - 7 * 24 * 3600_000L)
        lastDailyFlush = now
        try {
            while (true) {
                val items = outbox.peekDaily(500)
                if (items.isEmpty()) break
                val arr = JSONArray()
                items.forEach { arr.put(it.body) }
                val reply = api.call("POST", "/v1/daily-locations", JSONObject().put("points", arr))
                if (reply.code == 409) {
                    // Turned off on the server (e.g. from another phone): stop here too.
                    outbox.clearDaily()
                    store.daily = store.daily.put("enabled", false)
                    applyConfig()
                    break
                }
                if (!reply.ok && !reply.permanent) break
                outbox.remove(items.map { it.id })
                if (items.size < 500) break
            }
        } catch (e: IOException) {
            online = false
        } catch (e: Exception) {
            Log.e(TAG, "Daily flush failed", e)
        }
    }

    /** Applies the saved trigger and full-day settings: sensors, voice, tracking, notification. */
    private fun applyConfig() {
        val t = store.triggers
        val sosOn = store.sos != null
        val journey = store.journey
        val vehicle = journey?.optString("mode") in setOf("cab", "auto", "bus", "own_vehicle")
        val shakeMode = t.optString("shakeMode", "off")
        detectors.apply(
            Detectors.Config(
                shake = !sosOn && t.optBoolean("featureShake", true) && (shakeMode == "always" || (shakeMode == "journey" && journey != null)),
                fall = !sosOn && t.optBoolean("featureFall", true) && t.optBoolean("fallOn", false),
                crash = !sosOn && t.optBoolean("featureCrash", true) && t.optBoolean("driveMode", false) && journey != null && vehicle,
                shakeG = t.optDouble("shakeG", 2.5),
                crashG = t.optDouble("crashG", 4.0),
                fallG = t.optDouble("fallG", 3.0),
            ),
        )
        if (store.dailyOn) ActivityWatch.start(this) else ActivityWatch.stop(this)
        applyVoice()
        startOrStopDaily()
        updateNotification()
        emitState()
        stopIfIdle()
    }

    // ---- Voice SOS ----

    /** During a journey, or always when the user chose that. Not during an SOS: the recorder has the mic. */
    private fun voiceWanted(): Boolean {
        val t = store.triggers
        return store.sos == null && !voiceHeld && voiceOn(t) && (store.journey != null || t.optBoolean("voiceAlways", false))
    }

    private val voiceTick = Runnable {
        val before = voicePaused
        applyVoice()
        if (before != voicePaused) {
            updateNotification()
            emitState()
        }
    }

    /** Starts or stops listening, tries again when the microphone was lost, and warns the user. */
    private fun applyVoice() {
        handler.removeCallbacks(voiceTick)
        if (!voiceWanted()) {
            if (VoiceSos.listening && !VoiceSos.testing) VoiceSos.stop()
            voicePaused = false
            voiceFine()
            return
        }
        if (!VoiceSos.testing) {
            val t = store.triggers
            val lang = t.optString("voiceLang", "en")
            val phrase = t.optString("voicePhrase", "")
            if (MainActivity.visible) voiceRefused = false // Android gives the microphone to an app on screen
            val lost = VoiceSos.silent && MainActivity.visible
            if ((!VoiceSos.listening || voiceKey != "$lang|$phrase" || lost) && !voiceRefused) startVoice(lang, phrase)
            voicePaused = !VoiceSos.listening || VoiceSos.silent
            if (voicePaused) voiceProblem() else voiceFine()
        }
        handler.postDelayed(voiceTick, VOICE_CHECK_MS)
    }

    private fun startVoice(lang: String, phrase: String) {
        VoiceSos.stop()
        voiceKey = "$lang|$phrase"
        if (!goForeground(withMic = true) && VoiceSos.micAllowed(this)) {
            // Without it the phone would "listen" to silence.
            voiceRefused = true
            return
        }
        VoiceSos.start(this, lang, phrase,
            onHeard = { handler.post { if (voiceWanted()) onDetected("voice", emptyMap()) } },
            onStopped = {
                handler.post {
                    if (!VoiceSos.testing) VoiceSos.stop()
                    voicePaused = voiceWanted()
                    updateNotification()
                    emitState()
                }
            })
    }

    /** A call or another app has the microphone for a while: no alarm. Anything else is told once. */
    private fun voiceProblem() {
        val now = System.currentTimeMillis()
        if (voicePausedSince == 0L) voicePausedSince = now
        if (voiceWarned || MainActivity.visible) return
        if (voiceRefused || (!microphoneBusy() && now - voicePausedSince >= VOICE_WARN_MS)) {
            voiceWarned = true
            Alerts.voicePaused(this)
        }
    }

    private fun voiceFine() {
        voicePausedSince = 0L
        voiceWarned = false
        Alerts.clearVoicePaused(this)
    }

    private fun microphoneBusy(): Boolean {
        val am = getSystemService(AudioManager::class.java)
        return am.mode != AudioManager.MODE_NORMAL || am.activeRecordingConfigurations.size > (if (VoiceSos.listening) 1 else 0)
    }

    /**
     * A detection (shake, voice, crash, fall) starts the SOS countdown. App on screen: its own
     * countdown screen. App not on screen: Android only allows a banner there (BR-005), so the
     * engine counts down itself and sends the SOS unless the user taps Cancel.
     */
    private fun onDetected(trigger: String, extras: Map<String, String>) {
        Log.i(TAG, "Detected $trigger (sos running: ${store.sos != null})")
        if (store.sos != null || countdown != null) return
        val t = store.triggers
        val detection = trigger == "crash" || trigger == "fall"
        val seconds = if (detection) t.optInt("countdownSeconds", 10) else 0
        val quiet = !detection && t.optBoolean("quietCountdown", false)
        if (!MainActivity.visible) {
            startCountdown(trigger, if (detection) seconds else t.optInt("sosCountdownSeconds", 5), quiet, loud = detection)
            return
        }
        val data = HashMap<String, String>(extras)
        data["trigger"] = trigger
        data["quiet"] = quiet.toString()
        if (seconds > 0) data["seconds"] = seconds.toString()
        Alerts.detection(this, trigger, data, loud = detection)
        EngineBus.emit("launch", HashMap<String, Any?>(data).apply { put("action", "sos") })
    }

    /** The engine's own SOS countdown (null: none running). */
    private var countdown: Runnable? = null
    private var countdownInfo: JSONObject? = null

    private fun startCountdown(trigger: String, seconds: Int, quiet: Boolean, loud: Boolean) {
        val sosId = java.util.UUID.randomUUID().toString()
        val startedAt = System.currentTimeMillis()
        countdownInfo = JSONObject().put("sosId", sosId).put("trigger", trigger).put("startedAt", startedAt)
        val cancel = PendingIntent.getService(
            this, 8, Intent(this, SafetyService::class.java).setAction(ACTION_CANCEL_COUNTDOWN),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        var left = seconds.coerceAtLeast(1)
        val tick = object : Runnable {
            override fun run() {
                if (left <= 0) {
                    countdown = null
                    countdownInfo = null
                    Alerts.clearDetection(this@SafetyService)
                    startSos(
                        JSONObject()
                            .put("sosId", sosId)
                            .put("trigger", trigger)
                            .put("startedAt", startedAt)
                            .put("journeyId", store.journey?.optString("journeyId") ?: JSONObject.NULL)
                            .put("simFallbackSeconds", 10)
                            .toString(),
                    )
                    return
                }
                Alerts.countdown(this@SafetyService, trigger, left, cancel, first = left == seconds, loud = loud, quiet = quiet)
                left--
                handler.postDelayed(this, 1000L)
            }
        }
        countdown = tick
        handler.post(tick)
    }

    /** "Cancel" on the countdown popup: nothing is sent; the app records it as a false alarm. */
    private fun cancelCountdown() {
        val tick = countdown ?: return
        handler.removeCallbacks(tick)
        countdown = null
        Alerts.clearDetection(this)
        countdownInfo?.let {
            EngineBus.emit(
                "countdownCancelled",
                mapOf("sosId" to it.getString("sosId"), "trigger" to it.getString("trigger"), "startedAt" to it.getLong("startedAt")),
            )
        }
        countdownInfo = null
    }

    @SuppressLint("MissingPermission")
    private fun startTracking() {
        val fine = checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED
        val coarse = checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED
        locationOff = !fine && !coarse
        if (locationOff) return
        fused.removeLocationUpdates(locationCallback)
        trackingIntervalMs = intervalMs()
        // Full-day only (no SOS or journey): save battery unless in a vehicle.
        val dailyOnly = store.sos == null && store.journey == null
        val priority = if (dailyOnly && store.activity != "vehicle") Priority.PRIORITY_BALANCED_POWER_ACCURACY else Priority.PRIORITY_HIGH_ACCURACY
        val request = LocationRequest.Builder(priority, trackingIntervalMs)
            .setMinUpdateIntervalMillis(trackingIntervalMs / 2)
            .setWaitForAccurateLocation(false)
            .build()
        fused.requestLocationUpdates(request, locationCallback, thread.looper)
    }

    private fun stopTracking() {
        fused.removeLocationUpdates(locationCallback)
        trackingIntervalMs = 0
    }

    private fun intervalMs(): Long = when {
        store.sos != null -> if (batteryPct() < 15) 15_000L else 4_000L
        store.journey != null -> if (batteryPct() < 15) 15_000L else 7_000L
        // Full-day location (feature 7): fewer points when still.
        else -> when (store.activity) {
            "vehicle" -> 10_000L
            "walking" -> 30_000L
            "still" -> 300_000L
            else -> 60_000L
        }
    }

    // ---- Sending ----------------------------------------------------------------------------------

    private fun scheduleTicks() {
        handler.removeCallbacks(flushTick)
        handler.removeCallbacks(heartbeatTick)
        handler.postDelayed(flushTick, FLUSH_MS)
        handler.postDelayed(heartbeatTick, HEARTBEAT_MS)
    }

    private val flushTick = object : Runnable {
        override fun run() {
            flush()
            if (store.sos != null || store.journey != null || outbox.countOrdered() > 0) handler.postDelayed(this, FLUSH_MS)
            else stopIfIdle()
        }
    }

    private val heartbeatTick = object : Runnable {
        override fun run() {
            val sos = store.sos
            val journey = store.journey
            if (sos == null && journey == null) return
            // Audio did not start (or the permission was given later): try again, with the
            // microphone added to the foreground service first.
            if (sos != null && !audio.recording && audio.allowed() && batteryPct() >= 5) {
                goForeground()
                audio.start()
                emitState()
            }
            try {
                api.call("POST", "/v1/heartbeat", JSONObject().apply {
                    put("batteryPct", batteryPct())
                    put("network", network())
                    if (sos != null && sos.optBoolean("sentToServer")) put("sosId", serverSosId(sos))
                    journey?.let { put("journeyId", it.getString("journeyId")) }
                })
            } catch (e: IOException) {
                online = false
            }
            handler.postDelayed(this, HEARTBEAT_MS)
        }
    }

    /** Sends what is waiting, in order. Stops at the first network problem (tries again later). */
    private fun flush() {
        if (flushing || store.token == null) return
        flushing = true
        try {
            while (true) {
                val items = outbox.peekOrdered()
                if (items.isEmpty()) {
                    flushClips() // only once everything before them (e.g. the SOS) is on the server
                    flushDaily()
                    break
                }
                val first = items.first()
                val done: List<Long> = when (first.kind) {
                    "sos_start" -> sendSosStart(first)
                    "point" -> sendPoints(items.takeWhile { it.kind == "point" }.take(50))
                    "sos_end" -> simple(first, "POST", "/v1/sos/${first.body.getString("sosId")}/end", JSONObject().put("reason", "safe"))
                    "checkin" -> simple(first, "POST", "/v1/journeys/${first.body.getString("journeyId")}/checkins",
                        JSONObject().put("id", first.body.getString("id")).put("reason", first.body.getString("reason")))
                    else -> listOf(first.id)
                }
                if (done.isEmpty()) break
                outbox.remove(done)
                online = true
            }
        } catch (e: IOException) {
            online = false
        } catch (e: StopFlush) {
            // e.g. session ended; try again later
        } catch (e: Exception) {
            Log.e(TAG, "Flush failed", e)
        } finally {
            flushing = false
            emitState()
        }
    }

    private class StopFlush : Exception()

    private fun check(reply: Api.Reply, what: String): Boolean {
        if (reply.ok) return true
        if (reply.permanent) {
            Log.w(TAG, "$what refused (${reply.code}): ${reply.body.take(200)}")
            return true // drop it: sending it again will not help
        }
        throw StopFlush()
    }

    private fun simple(item: Outbox.Item, method: String, path: String, body: JSONObject): List<Long> {
        check(api.call(method, path, body), item.kind)
        return listOf(item.id)
    }

    private fun sendSosStart(item: Outbox.Item): List<Long> {
        val sos = store.sos
        val sosId = item.body.getString("sosId")
        val stored = if (sos?.optString("sosId") == sosId) sos else null
        val body = JSONObject().apply {
            put("id", sosId)
            put("trigger", stored?.optString("trigger") ?: "button")
            put("startedAt", iso(stored?.optLong("startedAt") ?: System.currentTimeMillis()))
            stored?.optString("journeyId")?.takeIf { it.isNotEmpty() }?.let { put("journeyId", it) }
            lastFix?.let { fix ->
                put("location", JSONObject().apply {
                    put("lat", fix.latitude)
                    put("lng", fix.longitude)
                    if (fix.hasAccuracy()) put("accuracyM", fix.accuracy.toDouble())
                })
            }
            val reached = stored?.optJSONArray("simSmsSentTo")
            if (reached != null && reached.length() > 0) put("simSmsSentTo", reached)
        }
        val reply = api.call("POST", "/v1/sos", body)
        check(reply, "SOS start")
        val serverId = if (reply.ok) reply.json.optString("id") else ""
        if (serverId.isNotEmpty() && serverId != sosId) {
            stored?.put("serverSosId", serverId)
            // Points, recordings, photos and "I'm safe" already waiting were saved with our own id.
            (outbox.peekOrdered(10_000) + outbox.peekClips(1_000)).filter { it.body.optString("sosId") == sosId && it.id != item.id }
                .forEach { outbox.update(it.id, it.body.put("sosId", serverId)) }
        }
        if (stored != null) {
            stored.put("sentToServer", true)
            store.sos = stored
            updateNotification()
        }
        return listOf(item.id)
    }

    private fun sendPoints(points: List<Outbox.Item>): List<Long> {
        val arr = JSONArray()
        points.forEach { arr.put(it.body) }
        val reply = api.call("POST", "/v1/locations", JSONObject().put("points", arr))
        if (reply.code == 409) endIfEndedOnServer()
        check(reply, "locations")
        return points.map { it.id }
    }

    /**
     * The server takes no more points because this SOS has ended there (stopped from History or from
     * another phone): stop here too, or the phone records on and says "SOS is active" forever.
     */
    private fun endIfEndedOnServer() {
        val sos = store.sos ?: return
        if (!sos.optBoolean("sentToServer")) return
        val reply = api.call("GET", "/v1/sos/${serverSosId(sos)}")
        if (reply.ok && reply.json.optString("status") == "ended") {
            Log.i(TAG, "This SOS has ended on the server: stopping here")
            endSos(sos.optString("sosId"))
        }
    }

    /**
     * Uploads waiting audio clips and SOS photos. One that fails waits longer each time (30 s … 10 min) and is
     * given up after a day; it stays on the phone either way. Never stops the other sending.
     */
    private fun flushClips() {
        if (uploading) return
        val now = System.currentTimeMillis()
        // Only what is due: waiting ones (or another account's) must not hold up newer ones.
        val due = outbox.peekClips().filter {
            val owner = it.body.optString("owner")
            val ours = owner.isEmpty() || owner == store.userId
            it.body.optLong("nextTryAt") <= now && (ours || now - it.body.optLong("recordedAt", now) > CLIP_GIVE_UP_MS)
        }
        if (due.isEmpty()) return
        uploading = true
        uploadHandler.post {
            try {
                upload(due.take(CLIPS_AT_ONCE))
            } catch (e: Exception) {
                Log.e(TAG, "Uploads failed", e)
            } finally {
                handler.post {
                    uploading = false
                    emitState()
                    stopIfIdle() // it waited for these
                }
            }
        }
    }

    private fun upload(items: List<Outbox.Item>) {
        for (item in items) {
            val now = System.currentTimeMillis()
            val b = item.body
            try {
                if (item.kind == "photo") {
                    outbox.remove(sendPhoto(item))
                } else {
                    outbox.remove(sendClip(item))
                    clips.setUploaded(clips.locate(b.getString("path")), true)
                }
            } catch (e: Exception) {
                val tries = b.optInt("tries") + 1
                if (now - b.optLong("recordedAt", now) > CLIP_GIVE_UP_MS) {
                    Log.w(TAG, "${item.kind} ${b.optString("clipId")}${b.optString("photoId")} not uploaded after a day; kept on the phone only")
                    outbox.remove(listOf(item.id))
                } else {
                    val wait = (30_000L shl (tries - 1).coerceAtMost(5)).coerceAtMost(600_000L)
                    outbox.update(item.id, b.put("tries", tries).put("nextTryAt", now + wait))
                }
            }
        }
    }

    private fun sendClip(item: Outbox.Item): List<Long> {
        val b = item.body
        // Never sent from another account.
        val owner = b.optString("owner")
        if (owner.isNotEmpty() && owner != store.userId) throw StopFlush()
        val file = clips.locate(b.getString("path"))
        if (!file.exists()) return listOf(item.id)
        val sosId = b.getString("sosId")
        val bytes = file.readBytes()
        val link = api.call("POST", "/v1/sos/$sosId/audio-upload", JSONObject().put("clipId", b.getString("clipId")).put("sizeBytes", bytes.size))
        if (!link.ok) {
            check(link, "clip link")
            return listOf(item.id) // refused for good (e.g. a test SOS); the clip stays on the phone
        }
        val l = link.json
        val headers = HashMap<String, String>()
        val h = l.getJSONObject("headers")
        h.keys().forEach { headers[it] = h.getString(it) }
        val put = api.put(l.getString("uploadUrl"), headers, bytes)
        if (put !in 200..299) throw StopFlush()
        val saved = api.call("POST", "/v1/sos/$sosId/audio", JSONObject().apply {
            put("clipId", b.getString("clipId"))
            put("recordedAt", iso(b.getLong("recordedAt")))
            put("durationS", b.getInt("seconds"))
        })
        check(saved, "clip")
        return listOf(item.id) // the encrypted file stays on the phone for listening (LocalClips)
    }

    // ---- Phone state ------------------------------------------------------------------------------

    private fun batteryPct(): Int =
        (getSystemService(Context.BATTERY_SERVICE) as BatteryManager).getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY).coerceIn(0, 100)

    private fun network(): String {
        val cm = getSystemService(ConnectivityManager::class.java)
        val caps = cm.getNetworkCapabilities(cm.activeNetwork) ?: return "none"
        return when {
            caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> "wifi"
            caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> "mobile"
            else -> "unknown"
        }
    }

    private fun emitState() {
        val sos = store.sos
        val sosClips = if (sos != null) clips.list(store.clipOwner, sos.optString("sosId")) else emptyList()
        val journey = store.journey
        val fix = lastFix
        val reached = sos?.optJSONArray("simSmsSentTo")
        EngineBus.emit("state", mapOf(
            "mode" to when {
                sos != null && journey != null -> "sos_journey"
                sos != null -> "sos"
                journey != null -> "journey"
                else -> "idle"
            },
            "sosId" to sos?.optString("sosId"),
            "sosSentToServer" to (sos?.optBoolean("sentToServer") ?: false),
            "simSmsSentTo" to (0 until (reached?.length() ?: 0)).map { reached!!.getString(it) },
            "journeyId" to journey?.optString("journeyId"),
            "journeyStatus" to watch?.status,
            "lastLat" to fix?.latitude,
            "lastLng" to fix?.longitude,
            "lastFixAt" to fix?.time,
            "accuracyM" to fix?.accuracy?.toDouble(),
            "batteryPct" to batteryPct(),
            "online" to online,
            "queued" to outbox.countOrdered(),
            "sosStartedAt" to sos?.optLong("startedAt"),
            "recording" to audio.recording,
            "audioOff" to (sos != null && !audio.allowed()),
            "audioError" to (if (sos != null && !audio.recording) audio.lastError else null),
            // How much was recorded in this SOS: saved clips + the clip being recorded now.
            "audioClips" to sosClips.size,
            "audioSavedSeconds" to sosClips.sumOf { it.optInt("seconds") },
            "audioClipSince" to (if (sos != null) audio.currentSince else 0L),
            "locationOff" to locationOff,
            // Phase 2
            "dailyOn" to store.dailyOn,
            "dailyActive" to dailyActive(),
            "dailyQueued" to outbox.countDaily(),
            "activity" to store.activity,
            "voiceListening" to VoiceSos.listening,
            "voicePaused" to voicePaused,
        ))
    }

    /** Answers true when the service may use the microphone now. */
    private fun goForeground(withMic: Boolean = false): Boolean {
        val journeyButton = store.journey != null && store.sos == null && store.triggers.optBoolean("journeySosButton", true)
        val n = Alerts.service(this, notificationText(), journeySosButton = journeyButton, sosOpen = store.sos != null, keep = store.sos != null || store.journey != null)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val locationAllowed = checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED ||
                checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED
            // Location only while something needs it (SOS, journey, full-day); shake "always on" and
            // fall detection alone run as a special-use service (Android 14+).
            val locationWork = store.sos != null || store.journey != null || store.dailyOn || outbox.countOrdered() > 0
            var type = if (locationWork && locationAllowed) ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION else 0
            val micWanted = store.sos != null || withMic || VoiceSos.listening || (voiceWanted() && !voiceRefused)
            val withoutMic = type
            if (micWanted && checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) {
                type = type or ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
            }
            val mic = type != withoutMic
            if (type == 0) {
                type = if (Build.VERSION.SDK_INT >= 34) ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE
                else ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION
            }
            // SOS photos with the screen off. Android gives the camera only to a service started while
            // the app is on screen; when it refuses, everything else must still start without it.
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R && store.sos != null && photosOn()) {
                try {
                    startForeground(Alerts.ID_SERVICE, n, type or ServiceInfo.FOREGROUND_SERVICE_TYPE_CAMERA)
                    return mic
                } catch (e: Exception) {
                    Log.w(TAG, "No camera in the background for this SOS", e)
                }
            }
            try {
                startForeground(Alerts.ID_SERVICE, n, type)
                return mic
            } catch (e: Exception) {
                // Only the microphone refused: location must go on without it.
                if (mic && withoutMic != 0) {
                    try {
                        startForeground(Alerts.ID_SERVICE, n, withoutMic)
                        Log.w(TAG, "No microphone in the background", e)
                        return false
                    } catch (e2: Exception) {
                        Log.w(TAG, "Location refused too", e2)
                    }
                }
                // e.g. started in the background while Android does not allow that type: try the
                // special-use type, and never let the safety service crash.
                Log.e(TAG, "startForeground with type $type failed", e)
                try {
                    if (Build.VERSION.SDK_INT >= 34) {
                        startForeground(Alerts.ID_SERVICE, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
                    } else {
                        startForeground(Alerts.ID_SERVICE, n)
                    }
                } catch (e2: Exception) {
                    Log.e(TAG, "startForeground failed", e2)
                }
                return false
            }
        } else {
            startForeground(Alerts.ID_SERVICE, n)
            return true
        }
    }

    private fun updateNotification() {
        goForeground()
    }

    /** The user always sees when the microphone is on (or should be, but is not). */
    private fun notificationText(): String {
        if (store.sos != null || store.journey != null || !voiceWanted()) return workText()
        val voice = if (voicePaused) "Voice SOS paused" else "Voice SOS is listening"
        val work = workText()
        return if (work == PROTECTION_ON) voice else "$work · $voice"
    }

    private fun workText(): String = when {
        store.sos != null && store.sos!!.optBoolean("sentToServer") -> "SOS active — your guardians can see your location"
        store.sos != null -> "SOS active — sending…"
        store.journey != null && voicePaused && store.triggers.optBoolean("voiceOn") -> "Journey on — Voice SOS paused"
        store.journey != null -> "Journey on — your guardians can follow you"
        outbox.countOrdered() > 0 -> "Sending saved updates…"
        store.dailyOn && !dailyActive() -> "Full-day location paused"
        store.dailyOn -> "Location on all day — only you can see it"
        else -> PROTECTION_ON
    }

    private fun resume() {
        // After a restart of the service or the phone: carry on with what was running.
        // Only if it is not running already: a new one starts counting the "stopped" minutes again.
        if (watch == null) store.journey?.let { watch = JourneyWatch(it) }
        if (store.sos != null) {
            acquireWakeLock()
            if (batteryPct() >= 5) audio.start()
            schedulePhotos()
        }
        if (store.sos != null || store.journey != null) {
            startTracking()
            scheduleTicks()
        } else if (outbox.count() > 0) { // also tries waiting clips once
            handler.postDelayed(flushTick, 0)
        }
        // After a restart: full-day location and the detectors carry on (feature 9).
        applyConfig()
    }

    /** Runs in the background for full-day location, "Always" shake or voice, or fall detection too. */
    private fun keepRunning(): Boolean {
        val t = store.triggers
        return store.dailyOn || t.optString("shakeMode") == "always" || t.optBoolean("fallOn", false) || voiceAlways(t)
    }

    private fun stopIfIdle() {
        if (store.sos == null && store.journey == null && outbox.countOrdered() == 0 && !uploading && !keepRunning()) {
            stopTracking()
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf()
        }
    }

    private fun acquireWakeLock() {
        if (wakeLock?.isHeld == true) return
        // Keeps the engine running during an SOS; released at the end (and after 4 hours at most).
        wakeLock = (getSystemService(Context.POWER_SERVICE) as PowerManager)
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "sarthi:sos")
            .apply { acquire(4 * 60 * 60 * 1000L) }
    }

    private fun releaseWakeLock() {
        wakeLock?.let { if (it.isHeld) it.release() }
        wakeLock = null
    }

    companion object {
        private const val TAG = "SafetyEngine"
        private const val PROTECTION_ON = "Protection on"
        private const val VOICE_CHECK_MS = 20_000L
        private const val VOICE_WARN_MS = 60_000L

        private fun voiceOn(t: JSONObject) = t.optBoolean("voiceOn", false) && t.optBoolean("featureVoice", true)
        private fun voiceAlways(t: JSONObject) = voiceOn(t) && t.optBoolean("voiceAlways", false)

        /** True while the service is alive: lets the app tell it to re-check (and stop) after a setting changed. */
        @Volatile
        var running = false

        /**
         * The phone's own voice input (the mic on Home) is open: Voice SOS lets go of the microphone,
         * or it would take it back every few seconds and the voice input would hear nothing.
         */
        @Volatile
        var voiceHeld = false

        /** Hold or release Voice SOS for the voice input, and tell a running engine at once. */
        fun holdVoice(context: Context, held: Boolean) {
            if (voiceHeld == held) return
            voiceHeld = held
            if (running) {
                try {
                    send(context, ACTION_CONFIG)
                } catch (e: Exception) {
                    // picked up by the engine's own check a few seconds later
                }
            }
        }
        const val ACTION_START_SOS = "sarthi.START_SOS"
        const val ACTION_END_SOS = "sarthi.END_SOS"
        const val ACTION_CANCEL_COUNTDOWN = "sarthi.CANCEL_COUNTDOWN"
        const val ACTION_SOS_PHOTOS = "sarthi.SOS_PHOTOS"
        const val ACTION_SEND_SOS_PHOTOS = "sarthi.SEND_SOS_PHOTOS"
        const val ACTION_START_JOURNEY = "sarthi.START_JOURNEY"
        const val ACTION_STOP_JOURNEY = "sarthi.STOP_JOURNEY"
        const val ACTION_CHECKIN_ANSWER = "sarthi.CHECKIN_ANSWER"
        const val ACTION_RESUME = "sarthi.RESUME"
        const val ACTION_CONFIG = "sarthi.CONFIG"
        const val ACTION_ACTIVITY = "sarthi.ACTIVITY"
        const val ACTION_DAILY_SEND = "sarthi.DAILY_SEND"
        private const val DAILY_POINT_BUSY_MS = 30_000L
        private const val DAILY_FLUSH_MS = 3 * 60_000L
        private const val FLUSH_MS = 5_000L
        private const val HEARTBEAT_MS = 45_000L
        private const val PHOTO_EVERY_MS = 60_000L
        /** Pairs the "Take photos" button may add after the automatic ones (keep in step with sos_photos.dart). */
        const val MANUAL_EXTRA_PAIRS = 10
        private const val MAX_PHOTO_BYTES = 1024 * 1024L
        private const val CLIP_GIVE_UP_MS = 24 * 3600_000L
        private const val CLIPS_AT_ONCE = 20

        private val isoFormat = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'", Locale.US).apply { timeZone = TimeZone.getTimeZone("UTC") }

        @Synchronized
        fun iso(ms: Long): String = isoFormat.format(Date(ms))

        fun send(context: Context, action: String, extras: Map<String, String> = emptyMap()) {
            val intent = Intent(context, SafetyService::class.java).setAction(action)
            extras.forEach { (k, v) -> intent.putExtra(k, v) }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) context.startForegroundService(intent) else context.startService(intent)
        }

        /** Voice SOS is on but not hearing anything. */
        fun voiceLost(context: Context): Boolean {
            val s = Store(context)
            return !voiceHeld && voiceOn(s.triggers) && s.sos == null && !VoiceSos.testing && (!VoiceSos.listening || VoiceSos.silent)
        }

        fun hasWork(context: Context): Boolean {
            val s = Store(context)
            val t = s.triggers
            return s.sos != null || s.journey != null || s.dailyOn ||
                t.optString("shakeMode") == "always" || t.optBoolean("fallOn", false) || voiceAlways(t)
        }
    }
}
