package com.seriadim.seri_adim

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.os.Build
import android.os.IBinder
import android.os.SystemClock
import java.util.Calendar

/**
 * Uygulama kapalıyken donanım sayacının değerini ara ara kaydeder.
 *
 * Sensör, maksimum raporlama gecikmesiyle (batching) kaydedilir: adımlar donanımda
 * birikir ve işlemci ancak birkaç dakikada bir uyanır. Her olayın gerçek zamanı
 * olay damgasından hesaplanır; böylece gece yarısından önceki adımlar doğru güne yazılır.
 */
class StepService : Service(), SensorEventListener {

    private lateinit var sensorManager: SensorManager
    private var pending: StepSamples.Sample? = null
    private var lastWritten: StepSamples.Sample? = null
    private var bootEpochMs = 0L
    private var receiverRegistered = false

    private val shutdownReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) = flushPending()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        sensorManager = getSystemService(Context.SENSOR_SERVICE) as SensorManager
        bootEpochMs = System.currentTimeMillis() - SystemClock.elapsedRealtime()
        lastWritten = StepSamples.last(this)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val sensor = sensorManager.getDefaultSensor(Sensor.TYPE_STEP_COUNTER)
        if (sensor == null || !hasPermission(this)) {
            stopSelf()
            return START_NOT_STICKY
        }
        try {
            startInForeground()
        } catch (e: Exception) {
            // Ön plan servisi başlatılamadıysa (ör. kısıtlama) sessizce vazgeç.
            stopSelf()
            return START_NOT_STICKY
        }
        sensorManager.unregisterListener(this)
        sensorManager.registerListener(this, sensor, SensorManager.SENSOR_DELAY_NORMAL, MAX_LATENCY_US)
        if (!receiverRegistered) {
            registerReceiver(shutdownReceiver, IntentFilter(Intent.ACTION_SHUTDOWN))
            receiverRegistered = true
        }
        return START_STICKY
    }

    override fun onDestroy() {
        sensorManager.unregisterListener(this)
        if (receiverRegistered) runCatching { unregisterReceiver(shutdownReceiver) }
        flushPending()
        super.onDestroy()
    }

    override fun onSensorChanged(event: SensorEvent) {
        val ageMs = (SystemClock.elapsedRealtimeNanos() - event.timestamp) / 1_000_000
        val ts = System.currentTimeMillis() - ageMs.coerceIn(0, MAX_AGE_MS)
        val sample = StepSamples.Sample(ts, event.values[0].toLong(), bootEpochMs)
        val written = lastWritten
        val prev = pending

        if (written == null || dayOf(sample.ts) != dayOf(written.ts)) {
            // Gün değişti: önceki günün son değerini, sonra yeni değeri yaz.
            if (prev != null && prev != written && dayOf(prev.ts) != dayOf(sample.ts)) write(prev)
            write(sample)
        } else if (sample.ts - written.ts >= WRITE_INTERVAL_MS) {
            write(sample)
        } else {
            pending = sample
        }
    }

    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {}

    private fun write(s: StepSamples.Sample) {
        StepSamples.append(this, s)
        lastWritten = s
        pending = null
    }

    private fun flushPending() {
        pending?.let { write(it) }
    }

    private fun dayOf(ts: Long): Int {
        val c = Calendar.getInstance().apply { timeInMillis = ts }
        return c.get(Calendar.YEAR) * 1000 + c.get(Calendar.DAY_OF_YEAR)
    }

    private fun startInForeground() {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= 26) {
            nm.createNotificationChannel(
                NotificationChannel(CHANNEL_ID, "Adım sayımı", NotificationManager.IMPORTANCE_MIN).apply {
                    description = "Uygulama kapalıyken adımların doğru güne yazılması için"
                    setShowBadge(false)
                }
            )
        }
        val open = PendingIntent.getActivity(
            this, 0,
            Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE,
        )
        val builder = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(this, CHANNEL_ID)
        else @Suppress("DEPRECATION") Notification.Builder(this)
        val notification = builder
            .setSmallIcon(R.drawable.ic_stat_steps)
            .setContentTitle("SeriAdım adımlarını sayıyor")
            .setContentIntent(open)
            .setOngoing(true)
            .setShowWhen(false)
            .build()
        if (Build.VERSION.SDK_INT >= 34) {
            startForeground(NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_HEALTH)
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    companion object {
        private const val CHANNEL_ID = "steps"
        private const val NOTIFICATION_ID = 1
        private const val MAX_LATENCY_US = 5 * 60 * 1_000_000 // 5 dk donanım biriktirme
        private const val WRITE_INTERVAL_MS = 10 * 60 * 1000L
        private const val MAX_AGE_MS = 6 * 60 * 60 * 1000L
        private const val PREFS = "seriadim_native"
        private const val KEY_ENABLED = "background_enabled"

        fun hasPermission(context: Context): Boolean =
            Build.VERSION.SDK_INT < 29 ||
                context.checkSelfPermission(Manifest.permission.ACTIVITY_RECOGNITION) == PackageManager.PERMISSION_GRANTED

        fun isEnabled(context: Context): Boolean =
            context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getBoolean(KEY_ENABLED, true)

        fun setEnabled(context: Context, enabled: Boolean) {
            context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putBoolean(KEY_ENABLED, enabled).apply()
            if (enabled) start(context) else context.stopService(Intent(context, StepService::class.java))
        }

        /** Açıksa ve izin varsa servisi başlatır; zaten çalışıyorsa bir şey yapmaz. */
        fun start(context: Context) {
            if (!isEnabled(context) || !hasPermission(context)) return
            val intent = Intent(context, StepService::class.java)
            runCatching {
                if (Build.VERSION.SDK_INT >= 26) context.startForegroundService(intent) else context.startService(intent)
            }
        }
    }
}

/** Cihaz açılınca ya da uygulama güncellenince servisi yeniden başlatır. */
class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            Intent.ACTION_BOOT_COMPLETED, Intent.ACTION_MY_PACKAGE_REPLACED -> StepService.start(context)
        }
    }
}

/** Servisin kaydettiği sayaç değerleri; Flutter tarafı açılışta okuyup temizler. */
object StepSamples {
    data class Sample(val ts: Long, val steps: Long, val boot: Long)

    private const val FILE = "seriadim_samples"
    private const val KEY = "samples"
    private const val MAX_LINES = 3000

    @Synchronized
    fun append(context: Context, s: Sample) {
        val prefs = context.getSharedPreferences(FILE, Context.MODE_PRIVATE)
        val lines = prefs.getString(KEY, "")!!.lineSequence().filter { it.isNotBlank() }.toMutableList()
        lines.add("${s.ts},${s.steps},${s.boot}")
        val trimmed = if (lines.size > MAX_LINES) lines.takeLast(MAX_LINES) else lines
        prefs.edit().putString(KEY, trimmed.joinToString("\n")).putString("last", "${s.ts},${s.steps},${s.boot}").apply()
    }

    fun last(context: Context): Sample? =
        context.getSharedPreferences(FILE, Context.MODE_PRIVATE).getString("last", null)?.let(::parse)

    /** Kayıtlı değerleri döndürür ve listeyi temizler (son değer servisin referansı olarak kalır). */
    @Synchronized
    fun take(context: Context): List<Map<String, Long>> {
        val prefs = context.getSharedPreferences(FILE, Context.MODE_PRIVATE)
        val list = prefs.getString(KEY, "")!!.lineSequence().mapNotNull(::parse).toList()
        prefs.edit().remove(KEY).apply()
        return list.map { mapOf("ts" to it.ts, "steps" to it.steps, "boot" to it.boot) }
    }

    private fun parse(line: String): Sample? {
        val p = line.split(',')
        if (p.size != 3) return null
        return Sample(p[0].toLongOrNull() ?: return null, p[1].toLongOrNull() ?: return null, p[2].toLongOrNull() ?: return null)
    }
}
