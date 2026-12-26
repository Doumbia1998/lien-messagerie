package app.axis.axis

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.util.Log
import android.view.WindowManager

/**
 * Son et écran pendant un appel. C'est l'appli qui choisit la sortie du son : le module LiveKit (Lives)
 * désactive au démarrage la gestion audio de flutter_webrtc, donc Helper.setSpeakerphoneOn n'a aucun effet.
 */
class CallAudio(private val activity: Activity) {
    private val am = activity.getSystemService(Context.AUDIO_SERVICE) as AudioManager
    private val handler = Handler(Looper.getMainLooper())
    private var active = false
    private var speaker = false
    private var focus: AudioFocusRequest? = null
    private var proximity: PowerManager.WakeLock? = null

    /** Casque branché ou retiré pendant l'appel : on suit, sauf si le haut-parleur est choisi. */
    private val devices = object : AudioDeviceCallback() {
        override fun onAudioDevicesAdded(added: Array<out AudioDeviceInfo>?) = follow()
        override fun onAudioDevicesRemoved(removed: Array<out AudioDeviceInfo>?) = follow()
        private fun follow() {
            if (active && !speaker) switchTo(false)
        }
    }

    fun start() {
        activity.volumeControlStream = AudioManager.STREAM_VOICE_CALL
        // L'écran ne se verrouille pas tout seul : Android couperait le micro au bout de quelques secondes.
        activity.window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        if (!active) {
            active = true
            am.registerAudioDeviceCallback(devices, handler)
        }
        // Garde le micro si l'utilisateur éteint l'écran ou change d'appli. startService : l'appli est affichée.
        try {
            activity.startService(Intent(activity, CallService::class.java))
        } catch (e: Exception) {
            Log.w(TAG, "Service d'appel : $e")
        }
    }

    /**
     * Haut-parleur ([on]) ou écouteur. [auto] : choix de départ, un casque branché reste prioritaire.
     * Renvoie true si le son sort vraiment du haut-parleur.
     */
    fun route(on: Boolean, auto: Boolean): Boolean {
        if (!active) return false
        speaker = on && !(auto && headset() != null)
        speaker = switchTo(speaker)
        return speaker
    }

    /** L'autre a décroché : la sonnerie est finie, les autres applis se taisent. */
    fun connected() {
        if (!active || focus != null || Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val attrs = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION)
            .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
            .build()
        focus = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT).setAudioAttributes(attrs).build()
            .also { am.requestAudioFocus(it) }
    }

    fun end() {
        activity.volumeControlStream = AudioManager.USE_DEFAULT_STREAM_TYPE
        activity.window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        activity.stopService(Intent(activity, CallService::class.java))
        near(false)
        if (!active) return
        active = false
        speaker = false
        am.unregisterAudioDeviceCallback(devices)
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) am.clearCommunicationDevice() else legacy(false, false)
            am.mode = AudioManager.MODE_NORMAL
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) focus?.let { am.abandonAudioFocusRequest(it) }
        } catch (e: Exception) {
            Log.w(TAG, "Fin du son de l'appel : $e")
        }
        focus = null
    }

    private fun outputs(): List<AudioDeviceInfo> =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) am.availableCommunicationDevices
        else am.getDevices(AudioManager.GET_DEVICES_OUTPUTS).toList()

    private fun headset(): AudioDeviceInfo? =
        HEADSETS.firstNotNullOfOrNull { type -> outputs().firstOrNull { it.type == type } }

    /** Renvoie true si le haut-parleur est la sortie obtenue. */
    private fun switchTo(on: Boolean): Boolean = try {
        am.mode = AudioManager.MODE_IN_COMMUNICATION
        val headset = headset()
        val done = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val target = if (on) builtIn(AudioDeviceInfo.TYPE_BUILTIN_SPEAKER)
            else headset ?: builtIn(AudioDeviceInfo.TYPE_BUILTIN_EARPIECE)
            // Tablette sans écouteur : le système choisit.
            if (target == null) { am.clearCommunicationDevice(); false } else am.setCommunicationDevice(target)
        } else {
            legacy(on, !on && headset?.type == AudioDeviceInfo.TYPE_BLUETOOTH_SCO)
            true
        }
        val loud = on && done
        // Téléphone à l'oreille : l'écran s'éteint, la joue ne peut plus toucher « Raccrocher ».
        near(!loud && headset == null && builtIn(AudioDeviceInfo.TYPE_BUILTIN_EARPIECE) != null)
        loud
    } catch (e: Exception) {
        Log.w(TAG, "Sortie du son : $e")
        false
    }

    private fun builtIn(type: Int) = outputs().firstOrNull { it.type == type }

    @Suppress("DEPRECATION")
    private fun legacy(speaker: Boolean, bluetooth: Boolean) {
        if (bluetooth) am.startBluetoothSco() else am.stopBluetoothSco()
        am.isBluetoothScoOn = bluetooth
        am.isSpeakerphoneOn = speaker
    }

    private fun near(on: Boolean) {
        try {
            if (on) {
                val pm = activity.getSystemService(Context.POWER_SERVICE) as PowerManager
                if (!pm.isWakeLockLevelSupported(PowerManager.PROXIMITY_SCREEN_OFF_WAKE_LOCK)) return
                val lock = proximity ?: pm.newWakeLock(PowerManager.PROXIMITY_SCREEN_OFF_WAKE_LOCK, "axis:appel")
                    .apply { setReferenceCounted(false) }.also { proximity = it }
                if (!lock.isHeld) lock.acquire(MAX_CALL_MS)
            } else {
                proximity?.let { if (it.isHeld) it.release() }
            }
        } catch (e: Exception) {
            Log.w(TAG, "Capteur de proximité : $e")
        }
    }

    private companion object {
        const val TAG = "AxisAppel"
        const val MAX_CALL_MS = 6 * 60 * 60 * 1000L

        /** Casques, du plus prioritaire au moins prioritaire. */
        val HEADSETS = listOf(
            AudioDeviceInfo.TYPE_BLE_HEADSET,
            AudioDeviceInfo.TYPE_BLUETOOTH_SCO,
            AudioDeviceInfo.TYPE_HEARING_AID,
            AudioDeviceInfo.TYPE_WIRED_HEADSET,
            AudioDeviceInfo.TYPE_WIRED_HEADPHONES,
            AudioDeviceInfo.TYPE_USB_HEADSET,
        )
    }
}
