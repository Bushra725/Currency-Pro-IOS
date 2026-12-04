package com.theoccess.currencypro

import android.app.Application
import com.google.firebase.analytics.FirebaseAnalytics
import com.google.firebase.analytics.FirebaseAnalytics.ConsentStatus
import com.google.firebase.analytics.FirebaseAnalytics.ConsentType

/// Grants Analytics consent at process start so the SDK can emit
/// first_open / session_start before Flutter's first frame.
class CurrencyProApplication : Application() {
    override fun onCreate() {
        super.onCreate()
        val analytics = FirebaseAnalytics.getInstance(this)
        analytics.setConsent(
            mapOf(
                ConsentType.ANALYTICS_STORAGE to ConsentStatus.GRANTED,
                ConsentType.AD_STORAGE to ConsentStatus.GRANTED,
                ConsentType.AD_USER_DATA to ConsentStatus.GRANTED,
                ConsentType.AD_PERSONALIZATION to ConsentStatus.GRANTED,
            ),
        )
        analytics.setAnalyticsCollectionEnabled(true)
    }
}
