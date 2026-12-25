package app.axis.axis

import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.media.AudioManager
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import android.provider.OpenableColumns
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import com.google.mlkit.common.model.DownloadConditions
import com.google.mlkit.nl.languageid.LanguageIdentification
import com.google.mlkit.nl.translate.TranslateLanguage
import com.google.mlkit.nl.translate.Translation
import com.google.mlkit.nl.translate.TranslatorOptions
import java.io.File

/**
 * Reçoit les fichiers partagés vers Axis Free (ex. export de discussion WhatsApp).
 * FlutterFragmentActivity : nécessaire à l’empreinte / au visage (local_auth).
 */
class MainActivity : FlutterFragmentActivity() {
    private var channel: MethodChannel? = null
    private val audio by lazy { CallAudio(this) }
    private val pending = mutableListOf<Map<String, String>>()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "axis/share").also {
            it.setMethodCallHandler { call, result ->
                when (call.method) {
                    "take" -> {
                        val out = ArrayList(pending)
                        pending.clear()
                        result.success(out)
                    }
                    else -> result.notImplemented()
                }
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "axis/translate").setMethodCallHandler { call, result ->
            when (call.method) {
                "supports" -> result.success(TranslateLanguage.fromLanguageTag(call.argument<String>("lang") ?: "") != null)
                "translate" -> translateOnDevice(call.argument<String>("text") ?: "", call.argument<String>("target") ?: "", result)
                else -> result.notImplemented()
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "axis/power").setMethodCallHandler { call, result ->
            when (call.method) {
                "status" -> result.success(powerStatus())
                "requestIgnoreBattery" -> result.success(openFirst(
                    Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, Uri.parse("package:$packageName")),
                    Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS),
                    appDetails()))
                "openFullScreen" -> result.success(openFirst(
                    Intent("android.settings.MANAGE_APP_USE_FULL_SCREEN_INTENT", Uri.parse("package:$packageName")),
                    appDetails()))
                "openNotifications" -> result.success(openFirst(
                    Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, packageName),
                    appDetails()))
                "openAppSettings" -> result.success(openFirst(appDetails()))
                else -> result.notImplemented()
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "axis/audio").setMethodCallHandler { call, result ->
            when (call.method) {
                // Pendant l'appel, les boutons de volume règlent le volume « Appel » (et pas celui des médias).
                "callStart" -> { audio.start(); result.success(null) }
                "callSpeaker" -> result.success(audio.route(call.argument<Boolean>("on") == true, call.argument<Boolean>("auto") == true))
                "callConnected" -> { audio.connected(); result.success(null) }
                "callLouder" -> result.success(callLouder())
                "callEnd" -> { audio.end(); result.success(null) }
                else -> result.notImplemented()
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "axis/update").setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "abis" -> result.success(Build.SUPPORTED_ABIS.toList())
                    "start" -> result.success(ApkUpdate.start(this, call.argument<String>("url")!!, call.argument<String>("file")!!, call.argument<String>("title") ?: "Axis Free"))
                    "query" -> result.success(ApkUpdate.query(this, (call.argument<Number>("id")!!).toLong()))
                    "cancel" -> { ApkUpdate.cancel(this, (call.argument<Number>("id")!!).toLong()); result.success(null) }
                    "install" -> result.success(ApkUpdate.install(this, call.argument<String>("path")!!, call.argument<String>("sha256")))
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("update", e.message ?: e.toString(), null)
            }
        }
        // Éditeur de Story : montage vidéo et enregistrement dans la galerie.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "axis/story").setMethodCallHandler { call, result ->
            StoryMedia.handle(this, call, result)
        }
        handle(intent)
    }

    /**
     * Ce qui empêche un appel de sonner quand l'appli est fermée : optimisation de la batterie,
     * notifications coupées, affichage plein écran refusé (Android 14 et plus).
     */
    /** Remonte le volume « Appel » à au moins 85 % s'il est plus bas (on ne le baisse jamais). */
    private fun callLouder(): Boolean = try {
        val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        val max = am.getStreamMaxVolume(AudioManager.STREAM_VOICE_CALL)
        val target = Math.ceil(max * 0.85).toInt().coerceAtMost(max)
        if (am.getStreamVolume(AudioManager.STREAM_VOICE_CALL) < target) {
            am.setStreamVolume(AudioManager.STREAM_VOICE_CALL, target, 0)
        }
        true
    } catch (e: Exception) {
        false // ex. mode Ne pas déranger qui interdit de changer le volume
    }

    private fun powerStatus(): Map<String, Any> {
        val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        return mapOf(
            "ignoringBattery" to pm.isIgnoringBatteryOptimizations(packageName),
            "notifications" to nm.areNotificationsEnabled(),
            "fullScreen" to (if (Build.VERSION.SDK_INT >= 34) nm.canUseFullScreenIntent() else true),
            "manufacturer" to (Build.MANUFACTURER ?: ""),
            "sdk" to Build.VERSION.SDK_INT,
        )
    }

    private fun appDetails() = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName"))

    /** Ouvre le premier écran de réglages disponible sur ce téléphone (les marques en retirent parfois). */
    private fun openFirst(vararg intents: Intent): Boolean {
        for (i in intents) {
            try {
                startActivity(i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                return true
            } catch (_: Exception) {
            }
        }
        return false
    }

    /**
     * Traduction sur le téléphone (Google ML Kit) : le texte ne quitte pas l'appareil.
     * Le modèle de chaque langue (~30 Mo) est téléchargé une seule fois.
     * Renvoie null si la langue du message ou la langue cible n'est pas gérée hors ligne.
     */
    private fun translateOnDevice(text: String, target: String, result: MethodChannel.Result) {
        val to = TranslateLanguage.fromLanguageTag(target)
        if (text.isBlank() || to == null) return result.success(null)
        val identifier = LanguageIdentification.getClient()
        identifier.identifyLanguage(text)
            .addOnSuccessListener { tag ->
                identifier.close()
                val from = if (tag == "und") null else TranslateLanguage.fromLanguageTag(tag)
                when {
                    from == null -> result.success(null)
                    from == to -> result.success(mapOf("text" to text, "source" to from))
                    else -> {
                        val translator = Translation.getClient(
                            TranslatorOptions.Builder().setSourceLanguage(from).setTargetLanguage(to).build()
                        )
                        translator.downloadModelIfNeeded(DownloadConditions.Builder().build())
                            .onSuccessTask { translator.translate(text) }
                            .addOnSuccessListener { out ->
                                translator.close()
                                result.success(mapOf("text" to out, "source" to from))
                            }
                            .addOnFailureListener { e ->
                                translator.close()
                                result.error("translate", e.message ?: "traduction impossible", null)
                            }
                    }
                }
            }
            .addOnFailureListener {
                identifier.close()
                result.success(null)
            }
    }

    override fun onDestroy() {
        audio.end() // appli fermée en plein appel : on rend le son et l'écran au téléphone
        super.onDestroy()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        if (handle(intent)) channel?.invokeMethod("shared", null)
    }

    @Suppress("DEPRECATION")
    private fun handle(intent: Intent?): Boolean {
        if (intent == null) return false
        val uris = mutableListOf<Uri>()
        when (intent.action) {
            Intent.ACTION_SEND -> {
                val u: Uri? = if (Build.VERSION.SDK_INT >= 33)
                    intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
                else intent.getParcelableExtra(Intent.EXTRA_STREAM)
                if (u != null) uris.add(u)
            }
            Intent.ACTION_SEND_MULTIPLE -> {
                val l: List<Uri>? = if (Build.VERSION.SDK_INT >= 33)
                    intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
                else intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM)
                if (l != null) uris.addAll(l)
            }
            else -> return false
        }
        if (uris.isEmpty()) return false
        val dir = File(cacheDir, "shared").apply { mkdirs() }
        val batch = System.currentTimeMillis().toString()
        var i = 0
        for (u in uris) {
            try {
                val name = displayName(u) ?: "fichier$i"
                val f = File(dir, "$batch-${i++}-${name.replace('/', '_')}")
                contentResolver.openInputStream(u)?.use { input -> f.outputStream().use { input.copyTo(it) } }
                pending.add(mapOf("path" to f.absolutePath, "name" to name, "batch" to batch))
            } catch (_: Exception) {
            }
        }
        // Ne pas retraiter le même partage si l'activité est recréée.
        intent.action = Intent.ACTION_MAIN
        return pending.isNotEmpty()
    }

    private fun displayName(u: Uri): String? {
        if (u.scheme == "file") return u.lastPathSegment
        return try {
            contentResolver.query(u, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
                if (c.moveToFirst()) c.getString(0) else null
            }
        } catch (_: Exception) {
            null
        }
    }
}
