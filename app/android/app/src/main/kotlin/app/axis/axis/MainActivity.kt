package app.axis.axis

import android.content.Intent
import android.net.Uri
import android.os.Build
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
        handle(intent)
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
