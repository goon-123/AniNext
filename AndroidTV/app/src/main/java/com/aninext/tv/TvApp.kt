package com.aninext.tv

import android.app.Activity
import android.app.Application
import android.os.Bundle

class TvApp : Application() {
    lateinit var link: Link
        private set

    override fun onCreate() {
        super.onCreate()
        link = Link(this)
        registerActivityLifecycleCallbacks(object : ActivityLifecycleCallbacks {
            // The next screen starts before the last one stops, so this only reaches zero when the app is left.
            private var shown = 0
            override fun onActivityStarted(activity: Activity) {
                shown++
                link.visible = true
            }
            override fun onActivityStopped(activity: Activity) {
                shown--
                if (shown == 0) link.visible = false
            }
            override fun onActivityCreated(activity: Activity, state: Bundle?) {}
            override fun onActivityResumed(activity: Activity) {}
            override fun onActivityPaused(activity: Activity) {}
            override fun onActivitySaveInstanceState(activity: Activity, state: Bundle) {}
            override fun onActivityDestroyed(activity: Activity) {}
        })
    }
}

val Activity.link: Link get() = (application as TvApp).link
