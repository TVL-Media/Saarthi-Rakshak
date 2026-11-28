package com.sarthirakshak.app.family

import android.app.AppOpsManager
import android.app.usage.UsageStatsManager
import android.content.Context
import android.content.pm.ApplicationInfo
import android.os.Process
import java.util.Calendar

/**
 * Reads how long each app was in the foreground today, from Android's own usage statistics.
 * It needs the "Usage access" permission, which only the person can switch on in Settings.
 * Only the app name, a category and seconds are read: never what was done inside an app.
 */
object UsageCollector {
    fun granted(ctx: Context): Boolean {
        val ops = ctx.getSystemService(Context.APP_OPS_SERVICE) as AppOpsManager
        @Suppress("DEPRECATION")
        val mode = ops.checkOpNoThrow(AppOpsManager.OPSTR_GET_USAGE_STATS, Process.myUid(), ctx.packageName)
        return mode == AppOpsManager.MODE_ALLOWED
    }

    /** Day start (local midnight) for "daysAgo" days back. */
    private fun dayStart(daysAgo: Int): Long {
        val c = Calendar.getInstance()
        c.set(Calendar.HOUR_OF_DAY, 0); c.set(Calendar.MINUTE, 0); c.set(Calendar.SECOND, 0); c.set(Calendar.MILLISECOND, 0)
        c.add(Calendar.DAY_OF_YEAR, -daysAgo)
        return c.timeInMillis
    }

    fun categoryOf(info: ApplicationInfo?): String {
        if (info == null) return "other"
        if (android.os.Build.VERSION.SDK_INT >= 26) {
            return when (info.category) {
                ApplicationInfo.CATEGORY_GAME -> "game"
                ApplicationInfo.CATEGORY_SOCIAL -> "social"
                ApplicationInfo.CATEGORY_VIDEO -> "video"
                ApplicationInfo.CATEGORY_PRODUCTIVITY -> "productivity"
                else -> if (info.flags and ApplicationInfo.FLAG_IS_GAME != 0) "game" else "other"
            }
        }
        @Suppress("DEPRECATION")
        return if (info.flags and ApplicationInfo.FLAG_IS_GAME != 0) "game" else "other"
    }

    /** One day of usage as a list of {app, label, category, seconds}. Empty when not allowed. */
    fun collect(ctx: Context, daysAgo: Int): List<Map<String, Any>> {
        if (!granted(ctx)) return emptyList()
        val usm = ctx.getSystemService(Context.USAGE_STATS_SERVICE) as UsageStatsManager
        val start = dayStart(daysAgo)
        val end = if (daysAgo == 0) System.currentTimeMillis() else start + 24L * 3600_000
        val pm = ctx.packageManager
        // queryAndAggregateUsageStats gives one total per app for exactly the window asked for.
        val stats = usm.queryAndAggregateUsageStats(start, end)
        return stats.values
            .filter { it.totalTimeInForeground >= 30_000 && it.packageName != ctx.packageName }
            .sortedByDescending { it.totalTimeInForeground }
            .take(60)
            .map {
                val info = try { pm.getApplicationInfo(it.packageName, 0) } catch (_: Exception) { null }
                val label = try { info?.let { i -> pm.getApplicationLabel(i).toString() } } catch (_: Exception) { null }
                mapOf(
                    "app" to it.packageName,
                    "label" to (label ?: it.packageName),
                    "category" to categoryOf(info),
                    "seconds" to (it.totalTimeInForeground / 1000L).toInt().coerceIn(0, 86400),
                )
            }
    }
}
