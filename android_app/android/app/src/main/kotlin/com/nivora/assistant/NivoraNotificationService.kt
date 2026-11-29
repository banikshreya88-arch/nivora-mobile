package com.nivora.assistant

import android.app.Notification
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import java.util.concurrent.CopyOnWriteArrayList

class NivoraNotificationService : NotificationListenerService() {
    companion object {
        val recentNotifications = CopyOnWriteArrayList<Map<String, String>>()
    }

    override fun onNotificationPosted(sbn: StatusBarNotification?) {
        val pkg = sbn?.packageName ?: return
        val extras = sbn.notification?.extras ?: return
        val title = extras.getCharSequence(Notification.EXTRA_TITLE)?.toString() ?: ""
        val text = extras.getCharSequence(Notification.EXTRA_TEXT)?.toString() ?: ""
        if (title.isBlank() && text.isBlank()) return

        val entry = mapOf(
            "package" to pkg,
            "title" to title,
            "text" to text
        )
        recentNotifications.add(0, entry)
        while (recentNotifications.size > 20) {
            recentNotifications.removeAt(recentNotifications.size - 1)
        }
    }
}
