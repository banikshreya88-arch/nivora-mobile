package com.nivora.assistant

import android.content.Intent
import android.os.Build
import android.telecom.Call
import android.telecom.CallScreeningService
import androidx.annotation.RequiresApi

@RequiresApi(Build.VERSION_CODES.N)
class NivoraCallScreeningService : CallScreeningService() {
    companion object {
        const val ACTION_INCOMING_CALL = "com.nivora.assistant.INCOMING_CALL"
    }

    override fun onScreenCall(callDetails: Call.Details) {
        val number = callDetails.handle?.schemeSpecificPart ?: "Unknown"
        val broadcast = Intent(ACTION_INCOMING_CALL).apply {
            setPackage(packageName)
            putExtra("number", number)
        }
        sendBroadcast(broadcast)

        // Allow incoming call normally (authorized foundation for future call assistant)
        respondToCall(callDetails, CallResponse.Builder().build())
    }
}
