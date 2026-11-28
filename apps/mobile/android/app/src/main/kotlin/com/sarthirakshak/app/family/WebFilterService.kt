package com.sarthirakshak.app.family

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Context
import android.content.Intent
import android.net.VpnService
import android.os.Build
import android.os.ParcelFileDescriptor
import java.io.FileInputStream
import java.io.FileOutputStream
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.InetAddress

/**
 * Website protection for a child's phone. It is a local "VPN" that only sees DNS lookups (the
 * question "what is the address of this website?"). Nothing leaves the phone except normal lookups
 * sent on to the real DNS server. A blocked website gets an "does not exist" answer. Page content,
 * searches and passwords are never seen. Only blocked attempts are remembered, for the parent.
 */
class WebFilterService : VpnService() {
    @Volatile private var running = false
    private var tun: ParcelFileDescriptor? = null
    private var worker: Thread? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            stopFilter()
            return START_NOT_STICKY
        }
        if (running) return START_STICKY
        startForegroundNote()
        val b = Builder()
            .setSession("Sarthi Rakshak website protection")
            .addAddress("10.77.0.2", 32)
            .addDnsServer(FAKE_DNS)
            .addRoute(FAKE_DNS, 32) // only lookups come through here; all other traffic is untouched
            .setBlocking(true)
        try { b.addDisallowedApplication(packageName) } catch (_: Exception) {}
        tun = try { b.establish() } catch (_: Exception) { null }
        if (tun == null) { stopSelf(); return START_NOT_STICKY }
        running = true
        prefs(this).edit().putBoolean(KEY_ON, true).apply()
        worker = Thread({ loop() }, "web-filter").also { it.isDaemon = true; it.start() }
        return START_STICKY
    }

    private fun startForegroundNote() {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= 26) nm.createNotificationChannel(NotificationChannel(CHANNEL, "Website protection", NotificationManager.IMPORTANCE_MIN))
        val n = (if (Build.VERSION.SDK_INT >= 26) Notification.Builder(this, CHANNEL) else @Suppress("DEPRECATION") Notification.Builder(this))
            .setContentTitle("Website protection is on")
            .setContentText("Set up by your parent. Only website names are checked.")
            .setSmallIcon(android.R.drawable.ic_lock_idle_lock)
            .setOngoing(true)
            .build()
        startForeground(NOTE_ID, n)
    }

    private fun stopFilter() {
        running = false
        prefs(this).edit().putBoolean(KEY_ON, false).apply()
        try { tun?.close() } catch (_: Exception) {}
        tun = null
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    override fun onRevoke() { // the person switched the VPN off in system settings
        stopFilter()
    }

    override fun onDestroy() {
        running = false
        try { tun?.close() } catch (_: Exception) {}
        super.onDestroy()
    }

    private fun loop() {
        val fd = tun ?: return
        val input = FileInputStream(fd.fileDescriptor)
        val output = FileOutputStream(fd.fileDescriptor)
        val buf = ByteArray(32767)
        var lists = Lists.load(this)
        var lastReload = System.currentTimeMillis()
        while (running) {
            val n = try { input.read(buf) } catch (_: Exception) { -1 }
            if (n < 0) break
            if (n < 28) continue
            if (System.currentTimeMillis() - lastReload > 30_000) { lists = Lists.load(this); lastReload = System.currentTimeMillis() }
            val packet = buf.copyOf(n)
            val reply = try { handle(packet, lists) } catch (_: Exception) { null }
            if (reply != null) try { output.write(reply) } catch (_: Exception) {}
        }
    }

    /** One IPv4 UDP packet to our fake DNS address. Returns the packet to write back, or null. */
    private fun handle(p: ByteArray, lists: Lists): ByteArray? {
        if ((p[0].toInt() shr 4) != 4) return null
        val ihl = (p[0].toInt() and 0x0f) * 4
        if (p[9].toInt() != 17 || p.size < ihl + 8) return null // UDP only
        val udpLen = ((p[ihl + 4].toInt() and 0xff) shl 8) or (p[ihl + 5].toInt() and 0xff)
        val dnsStart = ihl + 8
        val dnsLen = minOf(udpLen - 8, p.size - dnsStart)
        if (dnsLen < 12) return null
        val dns = p.copyOfRange(dnsStart, dnsStart + dnsLen)
        val name = Dns.questionName(dns)
        val blocked = name != null && lists.blocks(name)
        val answer: ByteArray = if (blocked) {
            Lists.remember(this, name!!)
            Dns.nxdomain(dns)
        } else {
            forward(dns) ?: return null
        }
        return buildReply(p, ihl, answer)
    }

    private fun forward(dns: ByteArray): ByteArray? {
        DatagramSocket().use { s ->
            protect(s) // this lookup must not go back into our own tunnel
            s.soTimeout = 4000
            s.connect(InetAddress.getByName(UPSTREAM_DNS), 53)
            s.send(DatagramPacket(dns, dns.size))
            val r = ByteArray(4096)
            val pkt = DatagramPacket(r, r.size)
            s.receive(pkt)
            return r.copyOf(pkt.length)
        }
    }

    private fun buildReply(req: ByteArray, ihl: Int, dns: ByteArray): ByteArray {
        val total = ihl + 8 + dns.size
        val out = ByteArray(total)
        System.arraycopy(req, 0, out, 0, ihl)
        out[2] = (total shr 8).toByte(); out[3] = total.toByte()
        // swap source and destination addresses
        System.arraycopy(req, 16, out, 12, 4)
        System.arraycopy(req, 12, out, 16, 4)
        out[8] = 64
        out[10] = 0; out[11] = 0
        val sum = checksum(out, ihl)
        out[10] = (sum shr 8).toByte(); out[11] = sum.toByte()
        // UDP header with ports swapped; a zero checksum is allowed for IPv4
        out[ihl] = req[ihl + 2]; out[ihl + 1] = req[ihl + 3]
        out[ihl + 2] = req[ihl]; out[ihl + 3] = req[ihl + 1]
        val udpLen = 8 + dns.size
        out[ihl + 4] = (udpLen shr 8).toByte(); out[ihl + 5] = udpLen.toByte()
        out[ihl + 6] = 0; out[ihl + 7] = 0
        System.arraycopy(dns, 0, out, ihl + 8, dns.size)
        return out
    }

    private fun checksum(b: ByteArray, len: Int): Int {
        var sum = 0L
        var i = 0
        while (i < len) { sum += ((b[i].toInt() and 0xff) shl 8) or (b[i + 1].toInt() and 0xff); i += 2 }
        while (sum shr 16 != 0L) sum = (sum and 0xffff) + (sum shr 16)
        return (sum.inv() and 0xffff).toInt()
    }

    companion object {
        const val ACTION_STOP = "com.sarthirakshak.app.WEB_FILTER_STOP"
        private const val FAKE_DNS = "10.77.0.1"
        private const val UPSTREAM_DNS = "8.8.8.8"
        private const val CHANNEL = "web_filter"
        private const val NOTE_ID = 4417
        const val KEY_ON = "on"
        fun prefs(c: Context) = c.getSharedPreferences("web_filter", Context.MODE_PRIVATE)
        fun isOn(c: Context) = prefs(c).getBoolean(KEY_ON, false)
        fun stop(c: Context) { c.startService(Intent(c, WebFilterService::class.java).setAction(ACTION_STOP)) }
    }
}

/** The lists the app downloaded: block, allow, and the version they came from. */
class Lists(private val block: Set<String>, private val allow: Set<String>) {
    fun blocks(host: String): Boolean {
        val h = host.lowercase().trimEnd('.')
        var cur = h
        // a parent allow always wins, then a block on the name or any parent of it
        while (true) {
            if (cur in allow) return false
            val dot = cur.indexOf('.')
            if (dot < 0) break
            cur = cur.substring(dot + 1)
        }
        cur = h
        while (true) {
            if (cur in block) return true
            val dot = cur.indexOf('.')
            if (dot < 0 || cur.count { it == '.' } < 1) break
            cur = cur.substring(dot + 1)
        }
        return false
    }

    companion object {
        private const val P = "web_filter"
        fun save(c: Context, block: List<String>, allow: List<String>, version: String) {
            c.getSharedPreferences(P, Context.MODE_PRIVATE).edit()
                .putStringSet("block", block.toSet()).putStringSet("allow", allow.toSet()).putString("version", version).apply()
        }
        fun load(c: Context): Lists {
            val p = c.getSharedPreferences(P, Context.MODE_PRIVATE)
            return Lists(p.getStringSet("block", emptySet()) ?: emptySet(), p.getStringSet("allow", emptySet()) ?: emptySet())
        }

        /** Blocked attempts waiting to be sent to the parent: one entry per website per 10 minutes. */
        @Synchronized fun remember(c: Context, domain: String) {
            val p = c.getSharedPreferences(P, Context.MODE_PRIVATE)
            val now = System.currentTimeMillis()
            val last = p.getLong("seen:$domain", 0)
            if (now - last < 10 * 60_000) return
            val queue = (p.getStringSet("queue", emptySet()) ?: emptySet()).toMutableSet()
            if (queue.size >= 100) return
            queue.add(domain)
            p.edit().putLong("seen:$domain", now).putStringSet("queue", queue).apply()
        }

        @Synchronized fun drain(c: Context): List<String> {
            val p = c.getSharedPreferences(P, Context.MODE_PRIVATE)
            val q = (p.getStringSet("queue", emptySet()) ?: emptySet()).toList()
            p.edit().remove("queue").apply()
            return q
        }
    }
}

/** Just enough of DNS to read the asked name and answer "does not exist". */
object Dns {
    fun questionName(d: ByteArray): String? {
        var i = 12
        val sb = StringBuilder()
        while (i < d.size) {
            val len = d[i].toInt() and 0xff
            if (len == 0) break
            if (len and 0xc0 != 0 || i + 1 + len > d.size) return null
            if (sb.isNotEmpty()) sb.append('.')
            sb.append(String(d, i + 1, len, Charsets.US_ASCII))
            i += 1 + len
        }
        return sb.toString().ifEmpty { null }
    }

    fun nxdomain(q: ByteArray): ByteArray {
        // keep the question, set QR=1, RA=1, RCODE=3 (name does not exist), no answers
        var end = 12
        while (end < q.size && q[end].toInt() != 0) end += (q[end].toInt() and 0xff) + 1
        end = minOf(end + 5, q.size) // null label + type + class
        val r = q.copyOf(end)
        r[2] = (0x80 or (q[2].toInt() and 0x01)).toByte() // QR, keep RD
        r[3] = 0x83.toByte() // RA + NXDOMAIN
        r[6] = 0; r[7] = 0; r[8] = 0; r[9] = 0; r[10] = 0; r[11] = 0
        return r
    }
}
