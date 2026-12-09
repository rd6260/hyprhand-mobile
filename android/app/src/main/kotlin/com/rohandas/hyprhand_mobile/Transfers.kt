package com.rohandas.hyprhand_mobile

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.Uri
import android.os.Environment
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.os.SystemClock
import android.provider.MediaStore
import android.provider.OpenableColumns
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.URL
import java.util.UUID

/** One file on its way between the phone and the rig. */
class Transfer(
    val id: String,
    /** Phone → rig. */
    val up: Boolean,
    var name: String,
    var size: Long,
    var done: Long = 0,
    /** queued, active, waiting (retrying), paused, done, failed, cancelled */
    @Volatile var state: String = "queued",
    var error: String? = null,
    /** Up: the content:// uri or a file of ours it is read from. */
    var source: String? = null,
    /** Up: the name the rig saved it under. Down: the content:// uri in Downloads. */
    var saved: String? = null,
    val added: Long = System.currentTimeMillis(),
) {
    @Transient var rate = 0.0
    @Transient var retryAt = 0L
    @Transient var tries = 0

    val finished get() = state == "done" || state == "failed" || state == "cancelled"

    /** Waiting for its turn, or to be retried. */
    val pending get() = state == "queued" || state == "waiting"

    fun json(): JSONObject = JSONObject()
        .put("id", id).put("up", up).put("name", name).put("size", size).put("done", done)
        .put("state", state).put("error", error).put("source", source).put("saved", saved)
        .put("added", added).put("rate", rate)

    companion object {
        fun from(o: JSONObject) = Transfer(
            o.getString("id"), o.getBoolean("up"), o.getString("name"), o.getLong("size"),
            o.optLong("done"), o.optString("state", "queued"), o.optStringOrNull("error"),
            o.optStringOrNull("source"), o.optStringOrNull("saved"), o.optLong("added"),
        )

        private fun JSONObject.optStringOrNull(k: String) = if (isNull(k)) null else optString(k)
    }
}

/** The transfer list, kept in a file so it outlives the process. */
object TransferStore {
    private val list = mutableListOf<Transfer>()
    private var loaded = false
    private var savedAt = 0L

    private fun file(c: Context) = File(c.filesDir, "transfers.json")

    @Synchronized fun all(c: Context): List<Transfer> {
        load(c)
        return list.toList()
    }

    @Synchronized private fun load(c: Context) {
        if (loaded) return
        loaded = true
        try {
            val a = JSONArray(file(c).readText())
            for (i in 0 until a.length()) list.add(Transfer.from(a.getJSONObject(i)))
        } catch (_: Exception) {}
        // Whatever was running when the process died picks up where it was.
        list.filter { it.state == "active" }.forEach { it.state = "queued" }
    }

    /** Writes the list; [force] = false skips writes less than 2 s apart. */
    @Synchronized fun save(c: Context, force: Boolean = true) {
        val now = SystemClock.elapsedRealtime()
        if (!force && now - savedAt < 2000) return
        savedAt = now
        val a = JSONArray()
        list.forEach { a.put(it.json()) }
        val tmp = File(c.filesDir, "transfers.json.tmp")
        tmp.writeText(a.toString())
        tmp.renameTo(file(c))
    }

    @Synchronized fun add(c: Context, items: List<Transfer>) {
        load(c)
        items.forEach { t -> if (list.none { it.id == t.id }) list.add(t) }
        save(c)
    }

    /** The next transfer to run: queued ones first, then retries that are due
     *  and haven't used up [maxTries]. [skip] is what was tried already. */
    @Synchronized fun next(c: Context, maxTries: Int, skip: Set<String> = emptySet()): Transfer? {
        load(c)
        val now = SystemClock.elapsedRealtime()
        val ok = list.filter { it.id !in skip }
        return ok.firstOrNull { it.state == "queued" }
            ?: ok.filter { it.state == "waiting" && it.retryAt <= now && it.tries < maxTries }
                .minByOrNull { it.retryAt }
    }

    /** Earliest retry among waiting transfers with tries left, if any. */
    @Synchronized fun nextRetry(c: Context, maxTries: Int): Long? {
        load(c)
        return list.filter { it.state == "waiting" && it.tries < maxTries }.minOfOrNull { it.retryAt }
    }

    @Synchronized fun clearFinished(c: Context) {
        load(c)
        list.removeAll { it.finished }
        save(c)
    }

    @Synchronized fun json(c: Context): String {
        load(c)
        val a = JSONArray()
        list.forEach { a.put(it.json()) }
        return a.toString()
    }
}

class RigGone(message: String) : Exception(message)
class Stopped : Exception()

/**
 * Moves files: uploads ask the rig how much it already has and send the
 * rest; downloads ask for the bytes after what is on the phone. Used by the
 * service (transfers started on the phone) and the periodic job (checks with
 * the app closed). [allowed] says whether to keep going.
 */
class TransferEngine(
    private val c: Context,
    private val changed: (force: Boolean) -> Unit,
    private val allowed: () -> Boolean,
) {
    @Volatile private var current: HttpURLConnection? = null
    @Volatile var currentId: String? = null
        private set
    var rig = ""

    /** Drops the connection of [id] (or whatever runs), so a pause bites at once. */
    fun abort(id: String?) {
        if (id != null && id != currentId) return
        val con = current ?: return
        Thread { try { con.disconnect() } catch (_: Exception) {} }.start()
    }

    /** Adds anything new in the rig's outbox as a download; how many. */
    fun poll(s: WidgetStore.Session): Int = checkOutbox(c, s)

    /** Runs one transfer. A dropped connection becomes "waiting", retried later
     *  from where it broke; [retryMs] is how soon. */
    fun run(s: WidgetStore.Session, t: Transfer, retryMs: (Int) -> Long) {
        rig = s.label
        t.state = "active"; t.error = null; t.rate = 0.0
        rateAt = 0
        currentId = t.id
        TransferStore.save(c)
        changed(true)
        try {
            if (t.up) upload(s, t) else download(s, t)
        } catch (e: Stopped) {
            // Paused or cancelled, or handed over to another runner.
            if (t.state == "active") t.state = "queued"
        } catch (e: RigGone) {
            t.state = "failed"; t.error = e.message
        } catch (e: Exception) {
            if (t.state == "active") {
                if (e is RigError && e.code == 401) {
                    t.state = "failed"; t.error = "Session expired: open the app to log in again"
                } else {
                    t.tries++
                    t.state = "waiting"
                    t.error = "Can't reach the rig, retrying"
                    t.retryAt = SystemClock.elapsedRealtime() + retryMs(t.tries)
                }
            }
        } finally {
            current = null
            currentId = null
            t.rate = 0.0
            TransferStore.save(c)
            changed(true)
        }
    }

    private fun stillGoing(t: Transfer) {
        if (t.state != "active" || !allowed()) throw Stopped()
    }

    private var rateAt = 0L
    private var rateDone = 0L

    private fun progress(t: Transfer, done: Long) {
        t.done = done
        val now = SystemClock.elapsedRealtime()
        if (rateAt == 0L || now - rateAt > 5000) { rateAt = now; rateDone = done }
        else if (now - rateAt >= 500) {
            val inst = (done - rateDone) * 1000.0 / (now - rateAt)
            t.rate = if (t.rate == 0.0) inst else t.rate * 0.6 + inst * 0.4
            rateAt = now; rateDone = done
        }
        TransferStore.save(c, force = false)
        changed(false)
    }

    // ── up ──

    private fun open(t: Transfer, offset: Long): InputStream {
        val src = t.source ?: throw RigGone("Lost track of the file")
        try {
            val fd: ParcelFileDescriptor = if (src.startsWith("content:"))
                c.contentResolver.openFileDescriptor(Uri.parse(src), "r") ?: throw IOException()
            else ParcelFileDescriptor.open(File(src), ParcelFileDescriptor.MODE_READ_ONLY)
            val s = ParcelFileDescriptor.AutoCloseInputStream(fd)
            try {
                s.channel.position(offset)
                return s
            } catch (_: Exception) {
                s.close() // a pipe: no seeking
            }
            val r = c.contentResolver.openInputStream(Uri.parse(src)) ?: throw IOException()
            var left = offset
            while (left > 0) {
                val n = r.skip(left)
                if (n <= 0) { if (r.read() < 0) break; left-- } else left -= n
            }
            return r
        } catch (e: SecurityException) {
            throw RigGone("No longer allowed to read this file")
        } catch (e: java.io.FileNotFoundException) {
            throw RigGone("The file is gone from the phone")
        }
    }

    private fun upload(s: WidgetStore.Session, t: Transfer) {
        val body = JSONObject().put("id", t.id).put("name", t.name).put("size", t.size).toString()
        var r = JSONObject(http(s, "POST", "/transfer/up", body))
        val offset = r.getLong("offset")
        progress(t, offset)
        if (!r.optBoolean("done")) {
            stillGoing(t)
            val con = connect(s, "PUT", "/transfer/up/${t.id}?offset=$offset")
            con.doOutput = true
            con.setFixedLengthStreamingMode(t.size - offset)
            con.setRequestProperty("Content-Type", "application/octet-stream")
            current = con
            var sent = offset
            open(t, offset).use { input ->
                con.outputStream.use { out ->
                    val buf = ByteArray(64 * 1024)
                    while (sent < t.size) {
                        stillGoing(t)
                        val n = input.read(buf, 0, minOf(buf.size.toLong(), t.size - sent).toInt())
                        if (n < 0) throw RigGone("The file got shorter while sending")
                        out.write(buf, 0, n)
                        sent += n
                        progress(t, sent)
                    }
                }
            }
            r = JSONObject(reply(con))
        }
        if (!r.optBoolean("done")) throw IOException("rig has ${r.optLong("offset")} of ${t.size}")
        t.done = t.size
        t.saved = r.optString("saved_as", t.name)
        t.state = "done"
        releaseSource(c, t)
    }

    // ── down ──

    private fun download(s: WidgetStore.Session, t: Transfer) {
        val cr = c.contentResolver
        var dest = t.saved?.let(Uri::parse)
        var have = 0L
        if (dest != null) {
            have = try {
                cr.openFileDescriptor(dest, "r")?.use { it.statSize } ?: -1
            } catch (_: Exception) { -1 }
            if (have < 0) { dest = null; have = 0 } // removed from Downloads meanwhile
        }
        if (dest == null) {
            val v = ContentValues().apply {
                put(MediaStore.Downloads.DISPLAY_NAME, t.name)
                put(MediaStore.Downloads.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS + "/hyprhand")
                put(MediaStore.Downloads.IS_PENDING, 1)
            }
            dest = cr.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, v)
                ?: throw RigGone("Couldn't create the file in Downloads")
            t.saved = dest.toString()
            TransferStore.save(c)
        }
        if (have < t.size || t.size == 0L) {
            stillGoing(t)
            val con = connect(s, "GET", "/transfer/out/${t.id}")
            if (have > 0) con.setRequestProperty("Range", "bytes=$have-")
            current = con
            val code = con.responseCode
            when {
                code == 404 || code == 410 -> {
                    con.disconnect()
                    throw RigGone("No longer on the rig")
                }
                code == 416 -> con.disconnect() // we already have it all
                code == 401 -> throw RigError(401, "Session expired")
                code >= 400 -> throw IOException("HTTP $code")
                else -> {
                    // 200 means the whole file, whatever we asked for.
                    if (code == 200) have = 0
                    progress(t, have)
                    val fd = cr.openFileDescriptor(dest, "rw") ?: throw IOException()
                    fd.use {
                        FileOutputStream(it.fileDescriptor).use { out ->
                            out.channel.truncate(have)
                            out.channel.position(have)
                            con.inputStream.use { input ->
                                val buf = ByteArray(64 * 1024)
                                var got = have
                                while (true) {
                                    stillGoing(t)
                                    val n = input.read(buf)
                                    if (n < 0) break
                                    out.write(buf, 0, n)
                                    got += n
                                    progress(t, got)
                                }
                                if (got < t.size) throw IOException("cut off at $got")
                            }
                        }
                    }
                }
            }
        }
        cr.update(dest, ContentValues().apply { put(MediaStore.Downloads.IS_PENDING, 0) }, null, null)
        try { http(s, "POST", "/transfer/out/${t.id}/done", "{}") } catch (_: Exception) {}
        t.done = t.size
        t.state = "done"
        TransferNotes.received(c, t, dest, rig)
    }

    companion object {
        /** A copy we made (shared files); deleted once sent. */
        fun ownedSource(c: Context, t: Transfer): File? {
            val p = t.source ?: return null
            if (p.startsWith("content:")) return null
            return File(p).takeIf { it.path.startsWith(c.filesDir.path) }
        }

        /** An upload is over: delete our copy, or give back the picker's read
         *  permission (Android caps how many an app may hold). */
        fun releaseSource(c: Context, t: Transfer) {
            if (!t.up) return
            ownedSource(c, t)?.delete()
            val src = t.source ?: return
            if (src.startsWith("content:")) try {
                c.contentResolver.releasePersistableUriPermission(Uri.parse(src), Intent.FLAG_GRANT_READ_URI_PERMISSION)
            } catch (_: Exception) {}
        }

        /** Adds anything new in the rig's outbox as a download; how many. */
        fun checkOutbox(c: Context, s: WidgetStore.Session): Int = try {
            val a = JSONArray(http(s, "GET", "/transfer/out"))
            val known = TransferStore.all(c).map { it.id }.toSet()
            val fresh = (0 until a.length()).map { a.getJSONObject(it) }
                .filter { it.getString("id") !in known }
                .map { Transfer(it.getString("id"), false, it.getString("name"), it.getLong("size")) }
            if (fresh.isNotEmpty()) TransferStore.add(c, fresh)
            fresh.size
        } catch (_: Exception) {
            0 // off the network, or an old server: next time
        }

        fun connect(s: WidgetStore.Session, method: String, path: String): HttpURLConnection {
            val con = URL(s.url.trimEnd('/') + path).openConnection() as HttpURLConnection
            con.requestMethod = method
            con.connectTimeout = 8000
            con.readTimeout = 30_000
            con.setRequestProperty("Cookie", "hyprhand_session=${s.token}")
            return con
        }

        fun reply(con: HttpURLConnection): String {
            try {
                val code = con.responseCode
                val text = (if (code < 400) con.inputStream else con.errorStream)
                    ?.bufferedReader()?.use { it.readText() } ?: ""
                if (code == 401) throw RigError(401, "Session expired")
                if (code == 404) throw RigGone("The rig doesn't support resumable transfers; update hyprhand")
                if (code >= 400) throw IOException("HTTP $code $text")
                return text
            } finally {
                con.disconnect()
            }
        }

        fun http(s: WidgetStore.Session, method: String, path: String, body: String? = null): String {
            val con = connect(s, method, path)
            if (body != null) {
                con.doOutput = true
                con.setRequestProperty("Content-Type", "application/json")
                con.outputStream.use { it.write(body.toByteArray()) }
            }
            return reply(con)
        }
    }
}

/**
 * The one place transfers are steered from: the app, and the Pause button on
 * the notification. Changes the list and stops whatever is running; only
 * starts the service when there is something to send or fetch.
 */
object TransferControl {
    /** The engine moving a file right now (service or job), if any. */
    @Volatile var engine: TransferEngine? = null

    /** Set by the activity while it is alive: gets the list as JSON. */
    @Volatile var onChange: ((String) -> Unit)? = null
    private val ui = Handler(Looper.getMainLooper())

    fun push(c: Context) {
        val cb = onChange ?: return
        val j = TransferStore.json(c)
        ui.post { cb(j) }
    }

    fun apply(c: Context, action: String, id: String?) {
        val hit = TransferStore.all(c).filter { id == null || it.id == id }
        val cancelled = mutableListOf<Transfer>()
        var start = false
        when (action) {
            "pause" -> hit.forEach { if (!it.finished && it.state != "paused") it.state = "paused" }
            "resume" -> hit.forEach {
                if (it.state == "paused" || it.state == "failed" || it.state == "waiting") {
                    it.state = "queued"; it.error = null; it.tries = 0
                    start = true
                }
            }
            "cancel" -> hit.filter { !it.finished }.forEach {
                it.state = "cancelled"
                cancelled.add(it)
            }
            "clear" -> {
                // Failed uploads could still have been resumed until now.
                hit.filter { it.finished }.forEach { TransferEngine.releaseSource(c, it) }
                TransferStore.clearFinished(c)
            }
        }
        TransferStore.save(c)
        if (action == "pause" || action == "cancel") engine?.abort(id)
        if (cancelled.isNotEmpty()) cleanUp(c, cancelled)
        if (start) TransferService.start(c)
        TransferSchedule.update(c)
        push(c)
    }

    /** Cancelled transfers: the phone's side goes at once, whether or not the
     *  rig can be reached; the rig's side is remembered until it gets through. */
    private fun cleanUp(c: Context, list: List<Transfer>) = Thread {
        // Let a running transfer drop its file first.
        val until = SystemClock.elapsedRealtime() + 3000
        while (list.any { it.id == engine?.currentId } && SystemClock.elapsedRealtime() < until) Thread.sleep(50)
        for (t in list) {
            if (t.up) TransferEngine.releaseSource(c, t)
            else t.saved?.let {
                // The half-written download in Downloads.
                try { c.contentResolver.delete(Uri.parse(it), null, null) } catch (_: Exception) {}
            }
            t.saved = null
            synchronized(this) {
                val p = TransferService.prefs(c)
                p.edit().putStringSet(FORGET, (p.getStringSet(FORGET, null) ?: emptySet()) + key(t)).apply()
            }
        }
        TransferStore.save(c)
        WidgetStore.session(c)?.let { forgetOnRig(c, it) }
        // Whatever didn't get through is retried by the periodic check.
        TransferSchedule.update(c)
    }.start()

    private const val FORGET = "forget"

    fun hasForgets(c: Context) = synchronized(this) {
        !TransferService.prefs(c).getStringSet(FORGET, null).isNullOrEmpty()
    }
    private fun key(t: Transfer) = (if (t.up) "up:" else "out:") + t.id

    /** Tells the rig about cancels it hasn't heard of yet (it was away). */
    fun forgetOnRig(c: Context, s: WidgetStore.Session) {
        val todo = synchronized(this) { TransferService.prefs(c).getStringSet(FORGET, null)?.toSet() } ?: return
        val gone = todo.filter { k ->
            val (dir, id) = k.split(":", limit = 2).let { it[0] to it.getOrElse(1) { "" } }
            try {
                TransferEngine.http(s, "DELETE", "/transfer/$dir/$id")
                true
            } catch (_: RigGone) {
                true // the rig has no such transfer: nothing left to do
            } catch (_: Exception) {
                false
            }
        }
        if (gone.isEmpty()) return
        synchronized(this) {
            val p = TransferService.prefs(c)
            p.edit().putStringSet(FORGET, (p.getStringSet(FORGET, null) ?: emptySet()) - gone.toSet()).apply()
        }
    }
}

/** The notification's buttons, without waking the service. */
class TransferActions : BroadcastReceiver() {
    override fun onReceive(c: Context, i: Intent) {
        val r = goAsync()
        Thread {
            try { TransferControl.apply(c, i.action ?: return@Thread, i.getStringExtra("id")) }
            finally { r.finish() }
        }.start()
    }
}

/**
 * Runs transfers in a foreground service, so they carry on with the app
 * closed. It is up only while files are moving: with nothing to do it stops,
 * and its notification goes with it. A transfer that keeps failing is left to
 * the periodic job.
 */
class TransferService : Service() {
    companion object {
        private const val TRIES = 6
        @Volatile var running = false
            private set

        fun prefs(c: Context) = c.getSharedPreferences("transfers", Context.MODE_PRIVATE)
        fun listening(c: Context) = prefs(c).getBoolean("listen", false)

        fun start(c: Context) {
            try {
                c.startForegroundService(Intent(c, TransferService::class.java))
            } catch (_: Exception) {
                // Not allowed from the background: the periodic job picks it up.
                TransferSchedule.update(c)
            }
        }

        fun setListening(c: Context, on: Boolean) {
            prefs(c).edit().putBoolean("listen", on).apply()
            TransferSchedule.update(c)
        }

        /** Queues files picked or shared on the phone for the rig. */
        fun send(c: Context, items: List<Transfer>) {
            TransferStore.add(c, items)
            if (items.isNotEmpty()) start(c)
            TransferControl.push(c)
        }

        /** The app is open: look for sends from the rig, and fetch any. */
        fun check(c: Context) {
            val s = WidgetStore.session(c) ?: return
            // A fresh go at anything that gave up while the rig was away.
            TransferStore.all(c).filter { it.state == "waiting" }.forEach { it.tries = 0; it.retryAt = 0 }
            TransferEngine.checkOutbox(c, s)
            TransferControl.forgetOnRig(c, s)
            if (TransferStore.all(c).any { it.pending }) start(c)
            TransferControl.push(c)
        }

        fun newId() = UUID.randomUUID().toString().replace("-", "")
    }

    private val ui = Handler(Looper.getMainLooper())
    private val lock = Object()
    private var worker: Thread? = null
    private var lastStart = 0
    private var lastNote = 0L
    private var lastPush = 0L
    private lateinit var engine: TransferEngine

    override fun onBind(i: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        running = true
        TransferNotes.channels(this)
        engine = TransferEngine(this, ::changed) { true }
    }

    override fun onDestroy() {
        running = false
        super.onDestroy()
    }

    override fun onStartCommand(i: Intent?, flags: Int, startId: Int): Int {
        // Must be in the foreground within seconds of every start.
        startForeground(TransferNotes.ID, TransferNotes.progress(this, engine.rig), ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
        synchronized(lock) {
            lastStart = startId
            if (worker == null) worker = Thread(::loop, "transfers").apply { start() }
            lock.notifyAll()
        }
        return START_NOT_STICKY
    }

    /** Android 15's daily cap on background transfers: pause, resume later. */
    override fun onTimeout(startId: Int, fgsType: Int) {
        TransferStore.all(this).filter { !it.finished && it.state != "paused" }.forEach {
            it.state = "paused"
            it.error = "Android's daily limit for background transfers is used up; resume later"
        }
        TransferStore.save(this)
        engine.abort(null)
        TransferControl.push(this)
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    private fun loop() {
        TransferControl.engine = engine
        while (true) {
            val s = WidgetStore.session(this)
            if (s == null) {
                TransferStore.all(this).filter { !it.finished && it.state != "paused" }.forEach {
                    it.state = "failed"; it.error = "Log in to a rig in the app first"
                }
                TransferStore.save(this)
            } else {
                val t = TransferStore.next(this, TRIES)
                if (t != null) {
                    engine.run(s, t) { tries -> 2000L shl (tries - 1).coerceAtMost(5) }
                    if (t.state == "waiting" && t.tries >= TRIES) t.error = "Can't reach the rig; trying again every 15 minutes"
                    continue
                }
            }
            synchronized(lock) {
                val retry = if (s == null) null else TransferStore.nextRetry(this, TRIES)
                if (retry == null) {
                    // Nothing moving: no service, no notification.
                    worker = null
                    TransferControl.engine = null
                    TransferStore.save(this)
                    TransferSchedule.update(this)
                    TransferControl.push(this)
                    ui.post {
                        // A start that came in meanwhile has its own worker.
                        synchronized(lock) {
                            if (worker == null) {
                                stopForeground(STOP_FOREGROUND_REMOVE)
                                stopSelf(lastStart)
                            }
                        }
                    }
                    return
                }
                changed(true)
                lock.wait((retry - SystemClock.elapsedRealtime()).coerceIn(200, 30_000))
            }
        }
    }

    private fun changed(force: Boolean) {
        val now = SystemClock.elapsedRealtime()
        if (force || now - lastPush >= 250) {
            lastPush = now
            TransferControl.push(this)
        }
        if (force || now - lastNote >= 1000) {
            lastNote = now
            TransferNotes.show(this, TransferNotes.progress(this, engine.rig))
        }
    }
}

/**
 * Every 15 minutes or so, with the app closed: fetches what the rig has sent
 * (if "receive in background" is on) and carries on with anything that broke
 * off. No notification unless a file is actually moving.
 */
class TransferJob : JobService() {
    @Volatile private var stop = false
    private var engine: TransferEngine? = null

    override fun onStartJob(p: JobParameters): Boolean {
        if (TransferService.running) return false
        stop = false
        Thread {
            val deadline = SystemClock.elapsedRealtime() + 8 * 60_000
            var lastNote = 0L
            var shown = false
            val e = TransferEngine(this, { force ->
                // Only once bytes flow: a rig that is away shows nothing.
                val now = SystemClock.elapsedRealtime()
                if (!force && now - lastNote >= 1000) {
                    lastNote = now
                    shown = true
                    TransferNotes.show(this, TransferNotes.progress(this, engine?.rig ?: ""))
                }
                TransferControl.push(this)
            }) {
                // Stop for the service (the app took over), the job's time, or Android.
                !stop && !TransferService.running && SystemClock.elapsedRealtime() < deadline
            }
            engine = e
            try {
                val s = WidgetStore.session(this)
                if (s != null) {
                    if (TransferService.listening(this)) e.poll(s)
                    TransferControl.forgetOnRig(this, s)
                    TransferControl.engine = e
                    val tried = mutableSetOf<String>()
                    while (!stop && !TransferService.running && SystemClock.elapsedRealtime() < deadline) {
                        // Each transfer gets one go per run; retries wait for the next.
                        val t = TransferStore.next(this, Int.MAX_VALUE, tried)
                            ?: TransferStore.all(this).firstOrNull { it.state == "waiting" && it.id !in tried }
                            ?: break
                        tried.add(t.id)
                        e.run(s, t) { 15 * 60_000L }
                    }
                }
            } finally {
                if (TransferControl.engine === e) TransferControl.engine = null
                if (shown) TransferNotes.clearProgress(this)
                TransferStore.save(this)
                TransferSchedule.update(this)
                TransferControl.push(this)
                jobFinished(p, false)
            }
        }.start()
        return true
    }

    override fun onStopJob(p: JobParameters): Boolean {
        stop = true
        engine?.abort(null)
        return false
    }
}

/** Keeps the periodic job scheduled while it has a reason to run. */
object TransferSchedule {
    private const val JOB = 4100

    /** Never throws: a check that can't be scheduled must not take the app down. */
    fun update(c: Context) = try {
        schedule(c)
    } catch (e: Exception) {
        android.util.Log.w("hyprhand", "couldn't schedule the transfer check", e)
    }

    private fun schedule(c: Context) {
        val js = c.getSystemService(JobScheduler::class.java)
        val want = TransferService.listening(c) ||
            TransferStore.all(c).any { it.pending } ||
            TransferControl.hasForgets(c)
        if (!want) {
            js.cancel(JOB)
            return
        }
        if (js.getPendingJob(JOB) != null) return
        js.schedule(
            JobInfo.Builder(JOB, ComponentName(c, TransferJob::class.java))
                .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                .setPeriodic(15 * 60_000L)
                .setPersisted(true)
                .build()
        )
    }
}

/** The progress notification (only while a file moves) and "received" ones. */
object TransferNotes {
    const val ID = 41
    private const val CHANNEL = "transfers"
    private const val CHANNEL_DONE = "transfers_done"

    fun channels(c: Context) {
        val nm = c.getSystemService(NotificationManager::class.java)
        nm.createNotificationChannel(
            NotificationChannel(CHANNEL, "File transfers", NotificationManager.IMPORTANCE_LOW)
                .apply { setShowBadge(false) }
        )
        nm.createNotificationChannel(
            NotificationChannel(CHANNEL_DONE, "Received files", NotificationManager.IMPORTANCE_DEFAULT)
        )
    }

    fun show(c: Context, n: Notification) {
        try {
            c.getSystemService(NotificationManager::class.java).notify(ID, n)
        } catch (_: SecurityException) {}
    }

    fun clearProgress(c: Context) = c.getSystemService(NotificationManager::class.java).cancel(ID)

    fun progress(c: Context, rig: String): Notification {
        channels(c)
        val all = TransferStore.all(c)
        val going = all.filter { it.state == "active" || it.pending }
        val cur = all.firstOrNull { it.state == "active" } ?: going.firstOrNull()
        val open = PendingIntent.getActivity(
            c, 0,
            Intent(c, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE,
        )
        val pause = PendingIntent.getBroadcast(
            c, 1,
            Intent(c, TransferActions::class.java).setAction("pause"),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val b = Notification.Builder(c, CHANNEL)
            .setContentIntent(open)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
        if (android.os.Build.VERSION.SDK_INT >= 31) {
            b.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
        }
        if (cur == null) {
            // Only seen for the moment between the last file and the service stopping.
            return b.setSmallIcon(android.R.drawable.stat_sys_upload_done)
                .setContentTitle("File transfers")
                .build()
        }
        b.setSmallIcon(if (cur.up) android.R.drawable.stat_sys_upload else android.R.drawable.stat_sys_download)
        b.setContentTitle((if (cur.up) "Sending " else "Receiving ") + cur.name)
        val pct = if (cur.size > 0) (cur.done * 100 / cur.size).toInt() else 0
        val more = if (going.size > 1) " · ${going.size - 1} more" else ""
        val speed = if (cur.rate > 0) " · ${human(cur.rate.toLong())}/s" else ""
        b.setContentText(
            if (cur.state == "waiting") "Can't reach ${rig.ifEmpty { "the rig" }}, retrying$more"
            else "${human(cur.done)} of ${human(cur.size)}$speed$more"
        )
        b.setProgress(100, pct, cur.state == "queued")
        b.addAction(Notification.Action.Builder(null as android.graphics.drawable.Icon?, "Pause", pause).build())
        return b.build()
    }

    fun received(c: Context, t: Transfer, uri: Uri, rig: String) {
        channels(c)
        val view = Intent(Intent.ACTION_VIEW).setDataAndType(uri, c.contentResolver.getType(uri) ?: "*/*")
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        val n = Notification.Builder(c, CHANNEL_DONE)
            .setSmallIcon(android.R.drawable.stat_sys_download_done)
            .setContentTitle("Received ${t.name}")
            .setContentText("From ${rig.ifEmpty { "the rig" }} · in Downloads/hyprhand")
            .setContentIntent(PendingIntent.getActivity(c, t.id.hashCode(), view, PendingIntent.FLAG_IMMUTABLE))
            .setAutoCancel(true)
            .build()
        try {
            c.getSystemService(NotificationManager::class.java).notify(t.id.hashCode(), n)
        } catch (_: SecurityException) {}
    }

    private fun human(n: Long): String {
        val u = arrayOf("B", "KB", "MB", "GB", "TB")
        var v = n.toDouble()
        var i = 0
        while (v >= 1024 && i < u.size - 1) { v /= 1024; i++ }
        return if (i == 0) "$n B" else String.format("%.1f %s", v, u[i])
    }
}

/** Reads what the picker or a share handed us into transfers. */
object TransferSources {
    /** Picked files: read in place, with permission kept across restarts. */
    fun picked(c: Context, uris: List<Uri>): List<Transfer> = uris.mapNotNull { u ->
        try {
            c.contentResolver.takePersistableUriPermission(u, Intent.FLAG_GRANT_READ_URI_PERMISSION)
        } catch (_: SecurityException) {}
        val (name, size) = meta(c, u)
        if (size >= 0) Transfer(TransferService.newId(), true, name, size, source = u.toString())
        else copy(c, u, name)
    }

    /** A file already in our own storage (from takeShare). */
    fun own(c: Context, path: String, name: String): Transfer? {
        val f = File(path)
        if (!f.exists() || !f.canonicalPath.startsWith(c.cacheDir.canonicalPath)) return null
        val dir = File(c.filesDir, "sending").apply { mkdirs() }
        val id = TransferService.newId()
        val to = File(dir, id)
        if (!f.renameTo(to)) {
            try { f.copyTo(to); f.delete() } catch (_: Exception) { return null }
        }
        return Transfer(id, true, name, to.length(), source = to.path)
    }

    private fun copy(c: Context, u: Uri, name: String): Transfer? = try {
        val dir = File(c.filesDir, "sending").apply { mkdirs() }
        val id = TransferService.newId()
        val to = File(dir, id)
        c.contentResolver.openInputStream(u)!!.use { s -> to.outputStream().use { s.copyTo(it) } }
        Transfer(id, true, name, to.length(), source = to.path)
    } catch (_: Exception) {
        null
    }

    private fun meta(c: Context, u: Uri): Pair<String, Long> {
        var name = u.lastPathSegment ?: "file"
        var size = -1L
        try {
            c.contentResolver.query(u, arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE), null, null, null)?.use {
                if (it.moveToFirst()) {
                    it.getString(0)?.let { n -> name = n }
                    if (!it.isNull(1)) size = it.getLong(1)
                }
            }
        } catch (_: Exception) {}
        return File(name).name.ifBlank { "file" } to size
    }
}
