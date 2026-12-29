package com.ballys.chat_app

import android.os.Build
import android.os.Bundle
import android.telecom.CallAudioState
import android.util.Log
import android.view.WindowManager
import com.hiennv.flutter_callkit_incoming.CallkitConnection
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    /** Set while away on Android 12 and older, so the recent apps screen stays blank. */
    private var securedWhileAway = false

    /** Between onPause and onResume. */
    private var away = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // The recent apps screen shows a blank card with the icon, not the
        // chats (as in WhatsApp). Screenshots still work.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            setRecentsScreenshotEnabled(false)
        }
    }

    // Before Android 13 the only way is a secure window, which also blocks
    // screenshots, so it is secure only while the app is away.
    override fun onPause() {
        away = true
        val flags = window.attributes.flags
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU &&
            (flags and WindowManager.LayoutParams.FLAG_SECURE) == 0
        ) {
            window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
            securedWhileAway = true
        }
        super.onPause()
    }

    override fun onResume() {
        super.onResume()
        away = false
        // Only what onPause set: anything else that wants a secure window keeps it.
        if (securedWhileAway) {
            window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
            securedWhileAway = false
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "chatwbee/call_audio")
            .setMethodCallHandler { call, result ->
                val callId = call.argument<String>("callId")
                when {
                    callId == null -> result.error("callId", "No call id", null)
                    call.method == "audioRoutes" -> result.success(CallAudioRoute.routes(callId))
                    call.method == "setAudioRoute" -> result.success(
                        CallAudioRoute.set(callId, call.argument<String>("route") ?: ""),
                    )
                    call.method == "resume" -> result.success(CallHold.resume(callId))
                    else -> result.notImplemented()
                }
            }

        // Screen sharing on calls: see ScreenShareService.
        val screenShare = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "chatwbee/screen_share")
        screenShare.setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> ScreenShareService.start(applicationContext) { started ->
                    result.success(started)
                }
                "stop" -> {
                    ScreenShareService.stop(applicationContext)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        ScreenShareService.onStopAsked = { screenShare.invokeMethod("stopAsked", null) }

        // A view once message is open: no screenshots or recordings of it
        // (MOBILE_INTEGRATION §8 "View once").
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "chatwbee/screen_security")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "secure" -> {
                        secureWindow(call.arguments == true)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }

        // What other apps share with this one: see ShareInActivity.
        val sharedIn = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "chatwbee/shared_in")
        sharedIn.setMethodCallHandler { call, result ->
            when (call.method) {
                "take" -> result.success(SharedInbox.take())
                else -> result.notImplemented()
            }
        }
        SharedInbox.onArrived = { sharedIn.invokeMethod("pending", null) }
    }

    private fun secureWindow(on: Boolean) {
        val secure = WindowManager.LayoutParams.FLAG_SECURE
        when {
            on -> {
                window.addFlags(secure)
                // Now the viewer's: onResume mustn't clear it.
                securedWhileAway = false
            }
            // Closed while away on Android 12 or older: it stays until
            // onResume, so the recent apps screen stays blank.
            away && Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ->
                securedWhileAway = true
            else -> window.clearFlags(secure)
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        ScreenShareService.onStopAsked = null
        SharedInbox.onArrived = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}

/**
 * "Resume" on the call screen, as on WhatsApp: takes the call's Telecom
 * connection off hold the way Telecom itself would, so
 * flutter_callkit_incoming makes it active again and tells Dart
 * (ACTION_CALL_TOGGLE_HOLD). If the other call is still going, Telecom
 * holds it, or ends it if it can't be held.
 */
object CallHold {
    private const val TAG = "CallHold"

    /** `false` when Telecom isn't hosting [callId]. */
    fun resume(callId: String): Boolean {
        val connection = CallkitConnection.find(callId) ?: return false
        return try {
            connection.onUnhold()
            true
        } catch (e: Exception) {
            Log.w(TAG, "Resuming $callId failed: ${e.message}")
            false
        }
    }
}

/**
 * flutter_callkit_incoming hosts each call in Telecom as a self-managed
 * connection. Telecom then owns the audio route and undoes changes made
 * straight on the AudioManager (which is what LiveKit does), so routes are
 * read from, and asked of, the call's connection instead.
 *
 * Route names match AudioRoute in lib/data/models/call_models.dart.
 */
@Suppress("DEPRECATION") // callAudioState/setAudioRoute: still how a Connection routes audio.
object CallAudioRoute {
    private const val TAG = "CallAudioRoute"

    /**
     * Where the call can play and where it does, with the Bluetooth
     * headset's name. `null` when Telecom isn't hosting [callId].
     */
    fun routes(callId: String): Map<String, Any?>? {
        val state = CallkitConnection.find(callId)?.callAudioState ?: return null
        val mask = state.supportedRouteMask
        val available = buildList {
            if (mask and CallAudioState.ROUTE_BLUETOOTH != 0) add("bluetooth")
            if (mask and CallAudioState.ROUTE_WIRED_HEADSET != 0) add("wired")
            if (mask and CallAudioState.ROUTE_EARPIECE != 0) add("earpiece")
            if (mask and CallAudioState.ROUTE_SPEAKER != 0) add("speaker")
        }
        val current = when (state.route) {
            CallAudioState.ROUTE_BLUETOOTH -> "bluetooth"
            CallAudioState.ROUTE_WIRED_HEADSET -> "wired"
            CallAudioState.ROUTE_EARPIECE -> "earpiece"
            CallAudioState.ROUTE_SPEAKER -> "speaker"
            else -> null
        }
        return mapOf(
            "available" to available,
            "current" to current,
            "bluetoothName" to bluetoothName(state),
        )
    }

    /** `false` when Telecom isn't hosting [callId]: LiveKit's routing is enough then. */
    fun set(callId: String, route: String): Boolean {
        val connection = CallkitConnection.find(callId) ?: return false
        val telecomRoute = when (route) {
            "speaker" -> CallAudioState.ROUTE_SPEAKER
            "bluetooth" -> CallAudioState.ROUTE_BLUETOOTH
            else -> CallAudioState.ROUTE_WIRED_OR_EARPIECE
        }
        return try {
            connection.setAudioRoute(telecomRoute)
            true
        } catch (e: Exception) {
            Log.w(TAG, "setAudioRoute($route) failed: ${e.message}")
            false
        }
    }

    /** Needs "Nearby devices" (BLUETOOTH_CONNECT) on Android 12+; else `null`. */
    private fun bluetoothName(state: CallAudioState): String? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P) return null
        val device = state.activeBluetoothDevice
            ?: state.supportedBluetoothDevices.firstOrNull()
            ?: return null
        return try {
            device.name
        } catch (e: SecurityException) {
            null
        }
    }
}
