package com.ballys.chat_app

import android.app.Activity
import android.app.Application
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import com.hiennv.flutter_callkit_incoming.CallkitConstants
import com.hiennv.flutter_callkit_incoming.CallkitEventCallback
import com.hiennv.flutter_callkit_incoming.CallkitIncomingActivity
import com.hiennv.flutter_callkit_incoming.CallkitNotificationManager
import com.hiennv.flutter_callkit_incoming.FlutterCallkitIncomingPlugin

class ChatApplication : Application() {
    override fun onCreate() {
        super.onCreate()
        // Here, not in MainActivity: a call push starts the app without it.
        registerActivityLifecycleCallbacks(IncomingCallScreens)
        FlutterCallkitIncomingPlugin.registerEventCallback(IncomingCallScreens)
    }
}

/**
 * Works around two bugs of flutter_callkit_incoming 3.1.6 as calls end; for
 * the other, see [forgetMissedCallPhoto].
 *
 * Closes the full screen incoming call (over the lock screen) once its call
 * is declined, over or answered elsewhere. flutter_callkit_incoming 3.1.6
 * means to, but addresses its "ended" broadcast to the activity's class, so
 * the receiver the activity registers never gets it and the screen stayed
 * until the ringing timed out.
 */
private object IncomingCallScreens : CallkitEventCallback, Application.ActivityLifecycleCallbacks {
    private val open = mutableSetOf<CallkitIncomingActivity>()

    /** When calls stopped ringing, for a screen that opens just after. */
    private val overAt = mutableMapOf<String, Long>()

    override fun onCallEvent(event: CallkitEventCallback.CallEvent, callData: Bundle) {
        // The screen closes itself when the user answers on it.
        if (event == CallkitEventCallback.CallEvent.ACCEPT) return
        forgetMissedCallPhoto()
        // Again once this call's own missed call notification has its photo.
        Handler(Looper.getMainLooper()).postDelayed(::forgetMissedCallPhoto, 10_000)
        val callId = callData.getString(CallkitConstants.EXTRA_CALLKIT_ID) ?: return
        val now = System.currentTimeMillis()
        overAt.values.removeAll { now - it > 60_000 }
        overAt[callId] = now
        open.filter { callOf(it)?.getString(CallkitConstants.EXTRA_CALLKIT_ID) == callId }
            .forEach { it.finishAndRemoveTask() }
    }

    /**
     * The plugin keeps the first missed call's photo loader, with that
     * notification's id, for every later one: a second missed call then
     * showed twice, once in place of the first. Clearing a missed call
     * notification drops the loader; this one never exists.
     */
    private fun forgetMissedCallPhoto() {
        FlutterCallkitIncomingPlugin.getInstance()?.getCallkitNotificationManager()
            ?.clearMissCallNotification(
                Bundle().apply { putString(CallkitConstants.EXTRA_CALLKIT_ID, "none") },
            )
    }

    override fun onActivityCreated(activity: Activity, savedInstanceState: Bundle?) {
        if (activity !is CallkitIncomingActivity) return
        open.add(activity)
        val call = callOf(activity) ?: return
        val over = overAt[call.getString(CallkitConstants.EXTRA_CALLKIT_ID)] ?: return
        // Not if it rang again since, e.g. invited back to a group call.
        val rangAt = call.getLong(CallkitNotificationManager.EXTRA_TIME_START_CALL, 0L)
        if (rangAt <= over) activity.finishAndRemoveTask()
    }

    override fun onActivityDestroyed(activity: Activity) {
        if (activity is CallkitIncomingActivity) open.remove(activity)
    }

    private fun callOf(activity: Activity): Bundle? =
        activity.intent?.getBundleExtra(CallkitConstants.EXTRA_CALLKIT_INCOMING_DATA)

    override fun onActivityStarted(activity: Activity) {}
    override fun onActivityResumed(activity: Activity) {}
    override fun onActivityPaused(activity: Activity) {}
    override fun onActivityStopped(activity: Activity) {}
    override fun onActivitySaveInstanceState(activity: Activity, outState: Bundle) {}
}
