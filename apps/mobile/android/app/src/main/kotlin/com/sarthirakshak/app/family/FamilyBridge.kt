package com.sarthirakshak.app.family

import android.app.Activity
import android.content.ComponentName
import android.content.Intent
import android.content.pm.PackageManager
import android.net.VpnService
import android.provider.Settings
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** The bridge for the family features ("sarthi/family"). Kept apart from the safety engine bridge. */
class FamilyBridge(private val activity: Activity, messenger: BinaryMessenger) {
    private var vpnResult: MethodChannel.Result? = null

    init {
        MethodChannel(messenger, "sarthi/family").setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "usageGranted" -> result.success(UsageCollector.granted(activity))
                    "openUsageSettings" -> {
                        activity.startActivity(Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS))
                        result.success(null)
                    }
                    "collectUsage" -> result.success(UsageCollector.collect(activity, call.argument<Int>("daysAgo") ?: 0))
                    "webFilterAvailable" -> result.success(webFilterAvailable())
                    "webFilterOn" -> result.success(webFilterAvailable() && WebFilterService.isOn(activity))
                    "setWebLists" -> {
                        Lists.save(
                            activity,
                            call.argument<List<String>>("block") ?: emptyList(),
                            call.argument<List<String>>("allow") ?: emptyList(),
                            call.argument<String>("version") ?: "",
                        )
                        result.success(null)
                    }
                    "startWebFilter" -> {
                        if (!webFilterAvailable()) { result.success(false); return@setMethodCallHandler }
                        val prep = VpnService.prepare(activity)
                        if (prep == null) {
                            activity.startService(Intent(activity, WebFilterService::class.java))
                            result.success(true)
                        } else {
                            vpnResult = result
                            @Suppress("DEPRECATION")
                            activity.startActivityForResult(prep, REQUEST_VPN)
                        }
                    }
                    "stopWebFilter" -> { if (webFilterAvailable()) WebFilterService.stop(activity); result.success(null) }
                    "drainBlocked" -> result.success(Lists.drain(activity))
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("family_error", e.message, null)
            }
        }
    }

    /**
     * Website protection needs WebFilterService in the manifest. The Play (release) build leaves it
     * out (src/release/AndroidManifest.xml), so check the installed app instead of assuming.
     */
    private fun webFilterAvailable(): Boolean = try {
        activity.packageManager.getServiceInfo(ComponentName(activity, WebFilterService::class.java), 0)
        true
    } catch (e: PackageManager.NameNotFoundException) {
        false
    }

    /** Called from MainActivity.onActivityResult. Returns true when the result was ours. */
    fun onActivityResult(requestCode: Int, resultCode: Int): Boolean {
        if (requestCode != REQUEST_VPN) return false
        val r = vpnResult ?: return true
        vpnResult = null
        if (resultCode == Activity.RESULT_OK) {
            activity.startService(Intent(activity, WebFilterService::class.java))
            r.success(true)
        } else {
            r.success(false)
        }
        return true
    }

    companion object { const val REQUEST_VPN = 7741 }
}
