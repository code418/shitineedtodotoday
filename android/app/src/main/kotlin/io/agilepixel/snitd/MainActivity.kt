package io.agilepixel.snitd

import android.app.NotificationChannel
import android.app.NotificationManager
import android.os.Build
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity

class MainActivity : FlutterActivity() {
  override fun onCreate(savedInstanceState: Bundle?) {
    super.onCreate(savedInstanceState)
    createRemindersChannel()
  }

  /**
   * The channel pushes arrive on (the manifest names it as FCM's default), so
   * system settings say "Reminders" and not "Miscellaneous". Creating a channel
   * that already exists changes nothing the user has set.
   */
  private fun createRemindersChannel() {
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
    val channel =
        NotificationChannel(
            getString(R.string.reminders_channel_id),
            getString(R.string.reminders_channel_name),
            NotificationManager.IMPORTANCE_DEFAULT,
        )
    channel.description = getString(R.string.reminders_channel_description)
    getSystemService(NotificationManager::class.java).createNotificationChannel(channel)
  }
}
