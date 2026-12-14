package nl.niek.dashboardcompanion

import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.provider.Settings

class PanelBootReceiver : BroadcastReceiver() {
    companion object {
        private fun canLaunch(context: Context) =
            Build.VERSION.SDK_INT < Build.VERSION_CODES.Q || Settings.canDrawOverlays(context)

        fun enabled(context: Context): Boolean {
            val receiver = ComponentName(context, PanelBootReceiver::class.java)
            if (context.packageManager.getComponentEnabledSetting(receiver) !=
                PackageManager.COMPONENT_ENABLED_STATE_ENABLED
            ) return false
            // Forget the opt-in if the user revoked special access.
            if (!canLaunch(context)) return setEnabled(context, false)
            return true
        }

        fun setEnabled(context: Context, enabled: Boolean): Boolean {
            if (enabled && !canLaunch(context)) return false
            val receiver = ComponentName(context, PanelBootReceiver::class.java)
            val state = if (enabled) PackageManager.COMPONENT_ENABLED_STATE_ENABLED
                else PackageManager.COMPONENT_ENABLED_STATE_DEFAULT
            context.packageManager.setComponentEnabledSetting(receiver, state, PackageManager.DONT_KILL_APP)
            return enabled
        }
    }

    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_BOOT_COMPLETED || !enabled(context)) return
        // Shelly can defer even a short startup alarm for hours.
        val activity = ComponentName(context, MainActivity::class.java)
        context.startActivity(Intent.makeMainActivity(activity).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }
}
