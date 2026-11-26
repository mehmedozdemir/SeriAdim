package com.seriadim.seri_adim

import android.annotation.SuppressLint
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Build
import android.os.IBinder
import android.os.Looper
import java.io.File

/**
 * Kullanıcının başlattığı bir yürüyüşü GPS ile kaydeder.
 * Yalnızca yürüyüş sırasında çalışır; konum 3 sn / 5 m aralıkla istenir.
 */
class WalkService : Service(), LocationListener, SensorEventListener {

    private lateinit var locationManager: LocationManager
    private lateinit var sensorManager: SensorManager

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        locationManager = getSystemService(Context.LOCATION_SERVICE) as LocationManager
        sensorManager = getSystemService(Context.SENSOR_SERVICE) as SensorManager
    }

    @SuppressLint("MissingPermission")
    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            WalkRecorder.finish(this)
            stopSelf()
            return START_NOT_STICKY
        }
        WalkRecorder.begin(this)
        try {
            startInForeground()
            val provider = if (Build.VERSION.SDK_INT >= 31 && locationManager.hasProvider(LocationManager.FUSED_PROVIDER))
                LocationManager.FUSED_PROVIDER else LocationManager.GPS_PROVIDER
            locationManager.removeUpdates(this)
            locationManager.requestLocationUpdates(provider, 3000L, 5f, this, Looper.getMainLooper())
        } catch (e: Exception) {
            WalkRecorder.finish(this)
            stopSelf()
            return START_NOT_STICKY
        }
        sensorManager.getDefaultSensor(Sensor.TYPE_STEP_COUNTER)?.let {
            sensorManager.unregisterListener(this)
            sensorManager.registerListener(this, it, SensorManager.SENSOR_DELAY_NORMAL)
        }
        return START_STICKY
    }

    override fun onDestroy() {
        locationManager.removeUpdates(this)
        sensorManager.unregisterListener(this)
        super.onDestroy()
    }

    override fun onLocationChanged(location: Location) = WalkRecorder.onLocation(this, location)

    override fun onSensorChanged(event: SensorEvent) = WalkRecorder.onStepCounter(this, event.values[0].toLong())

    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {}

    @Deprecated("Deprecated in Java")
    override fun onStatusChanged(provider: String?, status: Int, extras: android.os.Bundle?) {}
    override fun onProviderEnabled(provider: String) {}
    override fun onProviderDisabled(provider: String) {}

    private fun startInForeground() {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= 26) {
            nm.createNotificationChannel(
                NotificationChannel(CHANNEL_ID, "Yürüyüş kaydı", NotificationManager.IMPORTANCE_LOW).apply {
                    setShowBadge(false)
                }
            )
        }
        val open = PendingIntent.getActivity(
            this, 1,
            Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE,
        )
        val stop = PendingIntent.getService(
            this, 2,
            Intent(this, WalkService::class.java).setAction(ACTION_STOP),
            PendingIntent.FLAG_IMMUTABLE,
        )
        val builder = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(this, CHANNEL_ID)
        else @Suppress("DEPRECATION") Notification.Builder(this)
        val notification = builder
            .setSmallIcon(R.drawable.ic_stat_steps)
            .setContentTitle("Yürüyüş kaydediliyor")
            .setUsesChronometer(true)
            .setWhen(WalkRecorder.startedAt(this))
            .setContentIntent(open)
            .addAction(Notification.Action.Builder(null, "Bitir", stop).build())
            .setOngoing(true)
            .build()
        if (Build.VERSION.SDK_INT >= 29) {
            startForeground(NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION)
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    companion object {
        private const val CHANNEL_ID = "walk"
        private const val NOTIFICATION_ID = 2
        private const val ACTION_STOP = "com.seriadim.WALK_STOP"

        fun start(context: Context) {
            val intent = Intent(context, WalkService::class.java)
            if (Build.VERSION.SDK_INT >= 26) context.startForegroundService(intent) else context.startService(intent)
        }

        /** Yürüyüşü bitirir; kaydedilen yürüyüşün kimliğini (yoksa null) döndürür. */
        fun stop(context: Context): Long? {
            val id = WalkRecorder.finish(context)
            context.stopService(Intent(context, WalkService::class.java))
            return id
        }
    }
}

/**
 * Yürüyüş verisini dosyalarda tutar:
 *   walks/current.meta   -> başlangıç zamanı (aktif yürüyüş varsa)
 *   walks/current.csv    -> lat,lng,zaman (her nokta bir satır, sona eklenir)
 *   walks/<id>.meta      -> başlangıç,bitiş,mesafe(m),adım
 *   walks/<id>.csv       -> noktalar
 */
object WalkRecorder {
    private const val MAX_ACCURACY_M = 25f

    private var loaded = false
    private var start = 0L
    private var distance = 0.0
    private var lastLocation: Location? = null
    private var stepBase: Long? = null
    private var stepLast: Long? = null
    private val points = ArrayList<DoubleArray>()

    private fun dir(c: Context) = File(c.filesDir, "walks").apply { mkdirs() }
    private fun metaFile(c: Context) = File(dir(c), "current.meta")
    private fun csvFile(c: Context) = File(dir(c), "current.csv")

    /** Süreç yeniden başlatıldıysa aktif yürüyüşü dosyadan geri yükler. */
    private fun ensureLoaded(c: Context) {
        if (loaded) return
        loaded = true
        val meta = metaFile(c)
        if (!meta.exists()) return
        val p = meta.readText().split(',')
        start = p.getOrNull(0)?.toLongOrNull() ?: return
        stepBase = p.getOrNull(1)?.toLongOrNull()
        points.clear()
        distance = 0.0
        lastLocation = null
        csvFile(c).takeIf { it.exists() }?.forEachLine { line ->
            val v = line.split(',').mapNotNull { it.toDoubleOrNull() }
            if (v.size >= 3) addPoint(v[0], v[1], v[2])
        }
    }

    private fun addPoint(lat: Double, lng: Double, t: Double) {
        val loc = Location("r").apply { latitude = lat; longitude = lng }
        lastLocation?.let { distance += it.distanceTo(loc) }
        lastLocation = loc
        points.add(doubleArrayOf(lat, lng, t))
    }

    fun isActive(c: Context): Boolean {
        ensureLoaded(c)
        return start != 0L
    }

    fun startedAt(c: Context): Long {
        ensureLoaded(c)
        return if (start != 0L) start else System.currentTimeMillis()
    }

    fun begin(c: Context) {
        ensureLoaded(c)
        if (start != 0L) return // zaten sürüyor
        start = System.currentTimeMillis()
        distance = 0.0
        lastLocation = null
        stepBase = null
        stepLast = null
        points.clear()
        csvFile(c).delete()
        metaFile(c).writeText("$start,")
    }

    fun onLocation(c: Context, l: Location) {
        ensureLoaded(c)
        if (start == 0L) return
        if (l.hasAccuracy() && l.accuracy > MAX_ACCURACY_M) return
        addPoint(l.latitude, l.longitude, l.time.toDouble())
        csvFile(c).appendText("${l.latitude},${l.longitude},${l.time}\n")
    }

    fun onStepCounter(c: Context, value: Long) {
        ensureLoaded(c)
        if (start == 0L) return
        if (stepBase == null || value < stepBase!!) {
            stepBase = value
            metaFile(c).writeText("$start,$value")
        }
        stepLast = value
    }

    private fun steps(): Long = (stepLast ?: 0L) - (stepBase ?: stepLast ?: 0L)

    fun finish(c: Context): Long? {
        ensureLoaded(c)
        if (start == 0L) return null
        val id = start
        val end = System.currentTimeMillis()
        val saved = points.size >= 2
        if (saved) {
            csvFile(c).renameTo(File(dir(c), "$id.csv"))
            File(dir(c), "$id.meta").writeText("$start,$end,${distance.toLong()},${steps()}")
        } else {
            csvFile(c).delete()
        }
        metaFile(c).delete()
        start = 0L
        points.clear()
        lastLocation = null
        distance = 0.0
        stepBase = null
        stepLast = null
        return if (saved) id else null
    }

    fun status(c: Context, since: Int): Map<String, Any> {
        ensureLoaded(c)
        if (start == 0L) return mapOf("active" to false)
        val from = since.coerceIn(0, points.size)
        return mapOf(
            "active" to true,
            "start" to start,
            "distance" to distance,
            "steps" to steps(),
            "count" to points.size,
            "points" to points.subList(from, points.size).map { listOf(it[0], it[1]) },
        )
    }

    fun list(c: Context): List<Map<String, Any>> =
        dir(c).listFiles { f -> f.name.endsWith(".meta") && f.name != "current.meta" }.orEmpty()
            .mapNotNull { f ->
                val p = f.readText().split(',').map { it.toLongOrNull() }
                if (p.size < 4 || p.any { it == null }) null
                else mapOf("id" to p[0]!!, "start" to p[0]!!, "end" to p[1]!!, "distance" to p[2]!!, "steps" to p[3]!!)
            }
            .sortedByDescending { it["start"] as Long }

    fun points(c: Context, id: Long): List<List<Double>> {
        val f = File(dir(c), "$id.csv")
        if (!f.exists()) return emptyList()
        return f.readLines().mapNotNull { line ->
            val v = line.split(',').mapNotNull { it.toDoubleOrNull() }
            if (v.size >= 2) listOf(v[0], v[1]) else null
        }
    }

    fun delete(c: Context, id: Long) {
        File(dir(c), "$id.csv").delete()
        File(dir(c), "$id.meta").delete()
    }
}
