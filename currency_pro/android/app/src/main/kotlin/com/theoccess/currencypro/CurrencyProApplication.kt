package com.theoccess.currencypro

import android.app.Application
import android.content.Context
import com.google.firebase.analytics.FirebaseAnalytics
import com.google.firebase.analytics.FirebaseAnalytics.ConsentStatus
import com.google.firebase.analytics.FirebaseAnalytics.ConsentType

/// Grants Analytics consent at process start so the SDK can emit
/// first_open / session_start before Flutter's first frame.
///
/// Do not call logEvent("session_start"): it is reserved, dropped, and
/// replaced with an `error` event. Expire the previous 30-minute session
/// instead so the next real event starts a new session.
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
            analytics.setSessionTimeoutDuration(1)
        }
    }
}
