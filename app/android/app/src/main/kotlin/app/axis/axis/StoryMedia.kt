package app.axis.axis

import android.content.ContentValues
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.Effect
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.BitmapOverlay
import androidx.media3.effect.OverlayEffect
import androidx.media3.effect.Presentation
import androidx.media3.effect.TextureOverlay
import androidx.media3.transformer.Composition
import androidx.media3.transformer.EditedMediaItem
import androidx.media3.transformer.EditedMediaItemSequence
import androidx.media3.transformer.Effects
import androidx.media3.transformer.ExportException
import androidx.media3.transformer.ExportResult
import androidx.media3.transformer.ProgressHolder
import androidx.media3.transformer.Transformer
import com.google.common.collect.ImmutableList
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Éditeur de Story : montage vidéo sur le téléphone (Media3 Transformer, déjà livré avec le lecteur
 * vidéo) et enregistrement des photos et vidéos dans la galerie, album « Axis Free ».
 */
@OptIn(UnstableApi::class)
object StoryMedia {
    private var transformer: Transformer? = null
    private val holder = ProgressHolder()

    fun handle(context: Context, call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "exportVideo" -> export(context, call, result)
                "progress" -> result.success(progress())
                "saveToGallery" -> result.success(
                    saveToGallery(context, call.argument<String>("path")!!, call.argument<String>("name")!!, call.argument<String>("mime")!!)
                )
                else -> result.notImplemented()
            }
        } catch (e: Exception) {
            result.error("story", e.message ?: e.toString(), null)
        }
    }

    private fun progress(): Int {
        val t = transformer ?: return -1
        return if (t.getProgress(holder) == Transformer.PROGRESS_STATE_AVAILABLE) holder.progress else -1
    }

    /** Taille affichée de la vidéo (rotation appliquée). */
    private fun displaySize(path: String): Pair<Int, Int> {
        val r = MediaMetadataRetriever()
        try {
            r.setDataSource(path)
            val w = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)?.toIntOrNull() ?: 0
            val h = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toIntOrNull() ?: 0
            val rot = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)?.toIntOrNull() ?: 0
            return if (rot % 180 != 0) Pair(h, w) else Pair(w, h)
        } finally {
            r.release()
        }
    }

    private fun export(context: Context, call: MethodCall, result: MethodChannel.Result) {
        if (transformer != null) return result.error("story", "Un montage est déjà en cours", null)
        val input = call.argument<String>("input")!!
        val output = call.argument<String>("output")!!
        val startMs = (call.argument<Number>("startMs") ?: 0).toLong()
        val endMs = (call.argument<Number>("endMs") ?: 0).toLong()
        val overlayPath = call.argument<String>("overlay")
        val musicPath = call.argument<String>("music")
        val keepSound = call.argument<Boolean>("keepSound") ?: true

        val clip = MediaItem.ClippingConfiguration.Builder().setStartPositionMs(startMs)
        if (endMs > startMs) clip.setEndPositionMs(endMs)
        val item = MediaItem.Builder().setUri(Uri.fromFile(File(input))).setClippingConfiguration(clip.build()).build()

        // Vidéo trop grande (4K) : ramenée à 1080 p, plus légère à envoyer.
        val (w, h) = displaySize(input)
        val effects = mutableListOf<Effect>()
        var outW = w
        var outH = h
        val short = minOf(w, h)
        if (short > 1080) {
            effects.add(Presentation.createForShortSide(1080))
            outW = Math.round(w * 1080f / short)
            outH = Math.round(h * 1080f / short)
        }
        if (overlayPath != null && outW > 0 && outH > 0) {
            val raw = BitmapFactory.decodeFile(overlayPath)
            if (raw != null) {
                val bmp = if (raw.width == outW && raw.height == outH) raw else Bitmap.createScaledBitmap(raw, outW, outH, true)
                effects.add(OverlayEffect(ImmutableList.of<TextureOverlay>(BitmapOverlay.createStaticBitmapOverlay(bmp))))
            }
        }
        val edited = EditedMediaItem.Builder(item).setEffects(Effects(listOf(), effects)).build()
        val videoSeq = if (keepSound) EditedMediaItemSequence.withAudioAndVideoFrom(listOf(edited))
        else EditedMediaItemSequence.withVideoFrom(listOf(edited))
        val sequences = mutableListOf(videoSeq)
        if (musicPath != null) {
            val music = EditedMediaItem.Builder(MediaItem.fromUri(Uri.fromFile(File(musicPath)))).build()
            sequences.add(
                EditedMediaItemSequence.Builder(setOf(C.TRACK_TYPE_AUDIO)).addItem(music).setIsLooping(true).build()
            )
        }
        val composition = Composition.Builder(sequences).build()

        File(output).delete()
        val t = Transformer.Builder(context)
            .setVideoMimeType(MimeTypes.VIDEO_H264)
            .setAudioMimeType(MimeTypes.AUDIO_AAC)
            .addListener(object : Transformer.Listener {
                override fun onCompleted(composition: Composition, exportResult: ExportResult) {
                    transformer = null
                    result.success(output)
                }

                override fun onError(composition: Composition, exportResult: ExportResult, exportException: ExportException) {
                    transformer = null
                    result.error("story", exportException.message ?: "montage impossible", exportException.errorCodeName)
                }
            })
            .build()
        transformer = t
        t.start(composition, output)
    }

    /** Copie le fichier dans la galerie (Android 10 et plus). Renvoie false avant Android 10. */
    private fun saveToGallery(context: Context, path: String, name: String, mime: String): Boolean {
        if (Build.VERSION.SDK_INT < 29) return false
        val video = mime.startsWith("video/")
        val collection = if (video) MediaStore.Video.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        else MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, name)
            put(MediaStore.MediaColumns.MIME_TYPE, mime)
            put(MediaStore.MediaColumns.RELATIVE_PATH, if (video) "Movies/Axis Free" else "Pictures/Axis Free")
            put(MediaStore.MediaColumns.IS_PENDING, 1)
        }
        val resolver = context.contentResolver
        val uri = resolver.insert(collection, values) ?: return false
        try {
            resolver.openOutputStream(uri)?.use { out -> File(path).inputStream().use { it.copyTo(out) } } ?: throw Exception("écriture impossible")
            values.clear()
            values.put(MediaStore.MediaColumns.IS_PENDING, 0)
            resolver.update(uri, values, null, null)
            return true
        } catch (e: Exception) {
            resolver.delete(uri, null, null)
            throw e
        }
    }
}
