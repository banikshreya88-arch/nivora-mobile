package com.nivora.assistant

import android.Manifest
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.AudioTrack
import android.media.MediaRecorder
import android.net.Uri
import android.os.BatteryManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.AlarmClock
import android.provider.ContactsContract
import android.provider.Settings
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.net.URLEncoder
import kotlin.concurrent.thread

class MainActivity : FlutterActivity() {
    private val CHANNEL = "com.nivora.assistant/native"
    private val EVENT_CHANNEL = "com.nivora.assistant/events"

    private var eventSink: EventChannel.EventSink? = null
    private val mainHandler = Handler(Looper.getMainLooper())

    private var audioRecord: AudioRecord? = null
    private var isRecording = false
    private var audioTrack: AudioTrack? = null

    private val assistantReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            val action = intent?.action ?: return
            if (action == NivoraWakeService.ACTION_WAKE_DETECTED) {
                mainHandler.post {
                    eventSink?.success(mapOf("type" to "wake_word", "phrase" to "Hey NIVORA"))
                }
            } else if (action == NivoraCallScreeningService.ACTION_INCOMING_CALL) {
                val number = intent.getStringExtra("number") ?: "Unknown"
                val callerName = lookupContactName(number) ?: number
                mainHandler.post {
                    eventSink?.success(
                        mapOf(
                            "type" to "incoming_call",
                            "number" to number,
                            "name" to callerName
                        )
                    )
                }
            }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        val filter = IntentFilter().apply {
            addAction(NivoraWakeService.ACTION_WAKE_DETECTED)
            addAction(NivoraCallScreeningService.ACTION_INCOMING_CALL)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(assistantReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            registerReceiver(assistantReceiver, filter)
        }

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, EVENT_CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    eventSink = events
                }

                override fun onCancel(arguments: Any?) {
                    eventSink = null
                }
            })

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getDeviceInfo" -> result.success(getDeviceInfo())
                    "searchContacts" -> {
                        val q = call.argument<String>("query") ?: ""
                        result.success(searchContacts(q))
                    }
                    "makeCall" -> {
                        val number = call.argument<String>("phone_number") ?: ""
                        val name = call.argument<String>("contact_name") ?: ""
                        result.success(makeCall(number, name))
                    }
                    "sendWhatsApp" -> {
                        val number = call.argument<String>("phone_number") ?: ""
                        val name = call.argument<String>("contact_name") ?: ""
                        val msg = call.argument<String>("message") ?: ""
                        result.success(sendWhatsApp(number, name, msg))
                    }
                    "openApp" -> {
                        val appName = call.argument<String>("app_name") ?: ""
                        result.success(openAppByName(appName))
                    }
                    "readNotifications" -> result.success(NivoraNotificationService.recentNotifications.toList())
                    "openNotificationSettings" -> {
                        startActivity(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS))
                        result.success(true)
                    }
                    "setReminder" -> {
                        val title = call.argument<String>("title") ?: "NIVORA Reminder"
                        val hour = call.argument<Int>("hour") ?: 9
                        val minute = call.argument<Int>("minute") ?: 0
                        result.success(setReminder(title, hour, minute))
                    }
                    "startLiveAudio" -> {
                        startLiveAudio()
                        result.success(true)
                    }
                    "stopLiveAudio" -> {
                        stopLiveAudio()
                        result.success(true)
                    }
                    "playPcm24k" -> {
                        val bytes = call.argument<ByteArray>("bytes")
                        if (bytes != null) playPcm24k(bytes)
                        result.success(true)
                    }
                    "stopPcmPlayback" -> {
                        stopPcmPlayback()
                        result.success(true)
                    }
                    "startWakeWordService" -> {
                        val intent = Intent(this, NivoraWakeService::class.java)
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            startForegroundService(intent)
                        } else {
                            startService(intent)
                        }
                        result.success(true)
                    }
                    "stopWakeWordService" -> {
                        stopService(Intent(this, NivoraWakeService::class.java))
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun onDestroy() {
        stopLiveAudio()
        stopPcmPlayback()
        try {
            unregisterReceiver(assistantReceiver)
        } catch (_: Exception) {}
        super.onDestroy()
    }

    private fun getDeviceInfo(): Map<String, Any> {
        val bm = getSystemService(Context.BATTERY_SERVICE) as BatteryManager
        val level = bm.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY)
        val isCharging = bm.isCharging
        return mapOf(
            "battery_percent" to level,
            "is_charging" to isCharging,
            "device_model" to "${Build.MANUFACTURER} ${Build.MODEL}",
            "android_version" to Build.VERSION.RELEASE
        )
    }

    private fun searchContacts(query: String): List<Map<String, String>> {
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.READ_CONTACTS) != PackageManager.PERMISSION_GRANTED) {
            return emptyList()
        }
        val list = mutableListOf<Map<String, String>>()
        val uri = ContactsContract.CommonDataKinds.Phone.CONTENT_URI
        val proj = arrayOf(
            ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME,
            ContactsContract.CommonDataKinds.Phone.NUMBER
        )
        val sel = "${ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME} LIKE ?"
        val args = arrayOf("%$query%")
        contentResolver.query(uri, proj, sel, args, null)?.use { c ->
            while (c.moveToNext() && list.size < 10) {
                val n = c.getString(0) ?: ""
                val p = c.getString(1) ?: ""
                list.add(mapOf("name" to n, "phone" to p))
            }
        }
        return list
    }

    private fun lookupContactName(phoneNumber: String): String? {
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.READ_CONTACTS) != PackageManager.PERMISSION_GRANTED) {
            return null
        }
        val uri = Uri.withAppendedPath(ContactsContract.PhoneLookup.CONTENT_FILTER_URI, Uri.encode(phoneNumber))
        contentResolver.query(uri, arrayOf(ContactsContract.PhoneLookup.DISPLAY_NAME), null, null, null)?.use { c ->
            if (c.moveToFirst()) return c.getString(0)
        }
        return null
    }

    private fun makeCall(phoneNumber: String, contactName: String): Map<String, Any> {
        var target = phoneNumber.trim()
        if (target.isEmpty() && contactName.isNotEmpty()) {
            val matches = searchContacts(contactName)
            if (matches.isNotEmpty()) target = matches[0]["phone"] ?: ""
        }
        if (target.isEmpty()) return mapOf("ok" to false, "reason" to "No phone number found")

        val hasCallPerm = ContextCompat.checkSelfPermission(this, Manifest.permission.CALL_PHONE) == PackageManager.PERMISSION_GRANTED
        val intent = Intent(if (hasCallPerm) Intent.ACTION_CALL else Intent.ACTION_DIAL).apply {
            data = Uri.parse("tel:$target")
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        startActivity(intent)
        return mapOf("ok" to true, "number" to target)
    }

    private fun sendWhatsApp(phoneNumber: String, contactName: String, message: String): Map<String, Any> {
        var target = phoneNumber.trim()
        if (target.isEmpty() && contactName.isNotEmpty()) {
            val matches = searchContacts(contactName)
            if (matches.isNotEmpty()) target = matches[0]["phone"] ?: ""
        }
        val encoded = URLEncoder.encode(message, "UTF-8")
        return try {
            val intent = if (target.isNotEmpty()) {
                val cleanNum = target.replace(Regex("[^0-9+]"), "")
                Intent(Intent.ACTION_VIEW, Uri.parse("https://wa.me/$cleanNum?text=$encoded"))
            } else {
                Intent(Intent.ACTION_SEND).apply {
                    type = "text/plain"
                    setPackage("com.whatsapp")
                    putExtra(Intent.EXTRA_TEXT, message)
                }
            }
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            startActivity(intent)
            mapOf("ok" to true, "mode" to "whatsapp_intent")
        } catch (e: Exception) {
            mapOf("ok" to false, "reason" to (e.message ?: "WhatsApp not available"))
        }
    }

    private fun openAppByName(appName: String): Map<String, Any> {
        val pm = packageManager
        val apps = pm.getInstalledApplications(PackageManager.GET_META_DATA)
        val lower = appName.lowercase().trim()
        for (app in apps) {
            val label = pm.getApplicationLabel(app).toString().lowercase()
            if (label.contains(lower)) {
                val launch = pm.getLaunchIntentForPackage(app.packageName)
                if (launch != null) {
                    launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    startActivity(launch)
                    return mapOf("ok" to true, "app" to label)
                }
            }
        }
        return mapOf("ok" to false, "reason" to "App not found")
    }

    private fun setReminder(title: String, hour: Int, minute: Int): Map<String, Any> {
        return try {
            val intent = Intent(AlarmClock.ACTION_SET_ALARM).apply {
                putExtra(AlarmClock.EXTRA_MESSAGE, title)
                putExtra(AlarmClock.EXTRA_HOUR, hour.coerceIn(0, 23))
                putExtra(AlarmClock.EXTRA_MINUTES, minute.coerceIn(0, 59))
                putExtra(AlarmClock.EXTRA_SKIP_UI, false)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(intent)
            mapOf("ok" to true)
        } catch (e: Exception) {
            mapOf("ok" to false, "reason" to (e.message ?: "Could not set alarm"))
        }
    }

    private fun startLiveAudio() {
        if (isRecording) return
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
            return
        }
        val sampleRate = 16000
        val minBuf = AudioRecord.getMinBufferSize(
            sampleRate,
            AudioFormat.CHANNEL_IN_MONO,
            AudioFormat.ENCODING_PCM_16BIT
        ).coerceAtLeast(3200)

        audioRecord = AudioRecord(
            MediaRecorder.AudioSource.VOICE_COMMUNICATION,
            sampleRate,
            AudioFormat.CHANNEL_IN_MONO,
            AudioFormat.ENCODING_PCM_16BIT,
            minBuf
        )
        audioRecord?.startRecording()
        isRecording = true

        thread(start = true) {
            val buf = ByteArray(3200)
            while (isRecording) {
                val read = audioRecord?.read(buf, 0, buf.size) ?: 0
                if (read > 0) {
                    val chunk = buf.copyOf(read)
                    mainHandler.post {
                        eventSink?.success(mapOf("type" to "mic_pcm", "bytes" to chunk))
                    }
                }
            }
        }
    }

    private fun stopLiveAudio() {
        isRecording = false
        try {
            audioRecord?.stop()
            audioRecord?.release()
        } catch (_: Exception) {}
        audioRecord = null
    }

    private fun playPcm24k(bytes: ByteArray) {
        if (audioTrack == null) {
            val minBuf = AudioTrack.getMinBufferSize(
                24000,
                AudioFormat.CHANNEL_OUT_MONO,
                AudioFormat.ENCODING_PCM_16BIT
            ).coerceAtLeast(4800)

            audioTrack = AudioTrack.Builder()
                .setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_ASSISTANT)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                        .build()
                )
                .setAudioFormat(
                    AudioFormat.Builder()
                        .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                        .setSampleRate(24000)
                        .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                        .build()
                )
                .setBufferSizeInBytes(minBuf * 2)
                .setTransferMode(AudioTrack.MODE_STREAM)
                .build()
            audioTrack?.play()
        }
        audioTrack?.write(bytes, 0, bytes.size)
    }

    private fun stopPcmPlayback() {
        try {
            audioTrack?.pause()
            audioTrack?.flush()
        } catch (_: Exception) {}
    }
}
