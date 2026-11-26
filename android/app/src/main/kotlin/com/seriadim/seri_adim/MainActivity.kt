package com.seriadim.seri_adim

import android.content.Context
import android.content.Intent
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.os.Bundle
import android.os.SystemClock
import androidx.activity.result.ActivityResultLauncher
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch

/**
 * Flutter ile yerel taraf arasındaki köprü:
 *  - donanım adım sayacı (canlı akış),
 *  - arka plan adım kaydı,
 *  - Health Connect geçmişi,
 *  - GPS yürüyüş kaydı.
 */
class MainActivity : FlutterFragmentActivity() {

    private val scope = MainScope()
    private lateinit var health: HealthBridge
    private lateinit var permissionLauncher: ActivityResultLauncher<Set<String>>
    private var pendingPermissionResult: MethodChannel.Result? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        health = HealthBridge(this)
        permissionLauncher = registerForActivityResult(HealthBridge.permissionContract()) { granted ->
            pendingPermissionResult?.success(health.hasAllRequired(granted))
            pendingPermissionResult = null
        }
        super.onCreate(savedInstanceState)
    }

    override fun onDestroy() {
        scope.cancel()
        super.onDestroy()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        val sensorManager = getSystemService(Context.SENSOR_SERVICE) as SensorManager

        EventChannel(messenger, "seriadim/steps").setStreamHandler(StepStreamHandler(sensorManager))

        MethodChannel(messenger, "seriadim/native").setMethodCallHandler { call, result ->
            when (call.method) {
                "hasStepSensor" ->
                    result.success(sensorManager.getDefaultSensor(Sensor.TYPE_STEP_COUNTER) != null)
                "share" -> {
                    val send = Intent(Intent.ACTION_SEND).apply {
                        type = "text/plain"
                        putExtra(Intent.EXTRA_TEXT, call.argument<String>("text") ?: "")
                    }
                    startActivity(Intent.createChooser(send, null))
                    result.success(null)
                }

                // --- Arka plan adım kaydı ---
                "takeSamples" -> result.success(StepSamples.take(this))
                "getBackground" -> result.success(StepService.isEnabled(this))
                "setBackground" -> {
                    StepService.setEnabled(this, call.argument<Boolean>("enabled") ?: true)
                    result.success(null)
                }
                "startBackground" -> {
                    StepService.start(this)
                    result.success(null)
                }

                // --- Health Connect ---
                "hcStatus" -> scope.launch { result.success(health.status()) }
                "hcRequest" -> {
                    if (!health.isAvailable()) {
                        result.success(false)
                    } else {
                        pendingPermissionResult?.success(false)
                        pendingPermissionResult = result
                        scope.launch { permissionLauncher.launch(health.permissionsToRequest()) }
                    }
                }
                "hcOpenSettings" -> {
                    health.openSettings()
                    result.success(null)
                }
                "hcDailySteps" -> {
                    val days = call.argument<Int>("days") ?: 30
                    scope.launch {
                        try {
                            result.success(health.dailySteps(days))
                        } catch (e: Exception) {
                            result.error("HC", e.message, null)
                        }
                    }
                }

                // --- Yürüyüşler ---
                "walkStart" -> {
                    WalkService.start(this)
                    result.success(null)
                }
                "walkStop" -> result.success(WalkService.stop(this))
                "walkStatus" -> result.success(WalkRecorder.status(this, call.argument<Int>("since") ?: 0))
                "walkList" -> result.success(WalkRecorder.list(this))
                "walkPoints" -> result.success(WalkRecorder.points(this, (call.argument<Number>("id") ?: 0).toLong()))
                "walkDelete" -> {
                    WalkRecorder.delete(this, (call.argument<Number>("id") ?: 0).toLong())
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }
}

private class StepStreamHandler(private val sensorManager: SensorManager) : EventChannel.StreamHandler {
    private var listener: SensorEventListener? = null

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        val sensor = sensorManager.getDefaultSensor(Sensor.TYPE_STEP_COUNTER)
        if (sensor == null) {
            events.error("NO_SENSOR", "Bu cihazda adım sayar sensörü yok", null)
            return
        }
        val bootEpochMs = System.currentTimeMillis() - SystemClock.elapsedRealtime()
        val l = object : SensorEventListener {
            override fun onSensorChanged(event: SensorEvent) {
                events.success(mapOf("steps" to event.values[0].toLong(), "boot" to bootEpochMs))
            }

            override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {}
        }
        listener = l
        sensorManager.registerListener(l, sensor, SensorManager.SENSOR_DELAY_UI)
    }

    override fun onCancel(arguments: Any?) {
        listener?.let { sensorManager.unregisterListener(it) }
        listener = null
    }
}
