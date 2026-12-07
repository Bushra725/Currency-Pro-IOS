package com.theoccess.currencypro

import android.app.Application
import android.content.Context
import android.os.Handler
import android.os.Looper
import com.google.firebase.analytics.FirebaseAnalytics
import com.google.firebase.analytics.FirebaseAnalytics.ConsentStatus
import com.google.firebase.analytics.FirebaseAnalytics.ConsentType

/// Grants Analytics consent at process start so the SDK can emit
/// first_open / session_start before Flutter's first frame.
///
/// session_start is reserved: logEvent("session_start") is dropped. A 1ms
/// timeout is ignored (truncates to 0s = default 30 min). Use 1 second so
/// the previous launch expires, then restore 30 minutes after the first
/// sheet event has had time to start the new session.
class CurrencyProApplication : Application() {
    override fun onCreate() {
        super.onCreate()
        ensureAnalyticsSession(this)
    }

    companion object {
        @Volatile
        private var sessionArmed = false

        fun ensureAnalyticsSession(context: Context) {
            val analytics = FirebaseAnalytics.getInstance(context)
            analytics.setConsent(
                mapOf(
                    ConsentType.ANALYTICS_STORAGE to ConsentStatus.GRANTED,
                    ConsentType.AD_STORAGE to ConsentStatus.GRANTED,
                    ConsentType.AD_USER_DATA to ConsentStatus.GRANTED,
                    ConsentType.AD_PERSONALIZATION to ConsentStatus.GRANTED,
                ),
            )
            analytics.setAnalyticsCollectionEnabled(true)
            if (sessionArmed) return
            sessionArmed = true
            analytics.setSessionTimeoutDuration(1_000L)
            Handler(Looper.getMainLooper()).postDelayed({
                analytics.setSessionTimeoutDuration(1_800_000L)
            }, 10_000L)
        }
    }
}
