package com.seriadim.seri_adim

import android.content.Context
import android.content.Intent
import androidx.health.connect.client.HealthConnectClient
import androidx.health.connect.client.HealthConnectFeatures
import androidx.health.connect.client.PermissionController
import androidx.health.connect.client.permission.HealthPermission
import androidx.health.connect.client.records.StepsRecord
import androidx.health.connect.client.request.AggregateGroupByPeriodRequest
import androidx.health.connect.client.time.TimeRangeFilter
import java.time.LocalDate
import java.time.Period

/** Health Connect'ten günlük adım toplamlarını okur (yalnızca okuma, yazma yok). */
class HealthBridge(private val context: Context) {

    private val readSteps = HealthPermission.getReadPermission(StepsRecord::class)

    fun isAvailable(): Boolean =
        HealthConnectClient.getSdkStatus(context) == HealthConnectClient.SDK_AVAILABLE

    private val client by lazy { HealthConnectClient.getOrCreate(context) }

    private fun historySupported(): Boolean = runCatching {
        client.features.getFeatureStatus(HealthConnectFeatures.FEATURE_READ_HEALTH_DATA_HISTORY) ==
            HealthConnectFeatures.FEATURE_STATUS_AVAILABLE
    }.getOrDefault(false)

    fun permissionsToRequest(): Set<String> =
        if (historySupported()) setOf(readSteps, HealthPermission.PERMISSION_READ_HEALTH_DATA_HISTORY)
        else setOf(readSteps)

    fun hasAllRequired(granted: Set<String>) = readSteps in granted

    /** "unavailable", "denied" ya da "granted". */
    suspend fun status(): Map<String, Any> {
        if (!isAvailable()) return mapOf("state" to "unavailable")
        val granted = client.permissionController.getGrantedPermissions()
        return mapOf(
            "state" to if (readSteps in granted) "granted" else "denied",
            "history" to (HealthPermission.PERMISSION_READ_HEALTH_DATA_HISTORY in granted),
        )
    }

    /** Son [days] günün günlük adım toplamı: {"yyyy-MM-dd": adım}. Kaynaklar arası tekrarları Health Connect ayıklar. */
    suspend fun dailySteps(days: Int): Map<String, Long> {
        val today = LocalDate.now()
        val start = today.minusDays((days - 1).toLong()).atStartOfDay()
        val end = today.plusDays(1).atStartOfDay()
        val groups = client.aggregateGroupByPeriod(
            AggregateGroupByPeriodRequest(
                metrics = setOf(StepsRecord.COUNT_TOTAL),
                timeRangeFilter = TimeRangeFilter.between(start, end),
                timeRangeSlicer = Period.ofDays(1),
            )
        )
        val out = HashMap<String, Long>()
        for (g in groups) {
            val steps = g.result[StepsRecord.COUNT_TOTAL] ?: continue
            if (steps > 0) out[g.startTime.toLocalDate().toString()] = steps
        }
        return out
    }

    fun openSettings() {
        val intent = Intent(HealthConnectClient.ACTION_HEALTH_CONNECT_SETTINGS)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        runCatching { context.startActivity(intent) }
    }

    companion object {
        fun permissionContract() = PermissionController.createRequestPermissionResultContract()
    }
}
