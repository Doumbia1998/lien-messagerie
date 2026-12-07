package app.axis.axis

import android.app.DownloadManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.Settings
import androidx.core.content.FileProvider
import java.io.File
import java.security.MessageDigest

/** Donne l'APK téléchargée à l'installeur Android (chemin déclaré dans res/xml/update_paths.xml). */
class UpdateFileProvider : FileProvider()

/**
 * Mise à jour dans l'appli par le gestionnaire de téléchargements d'Android : en 4G, il reprend tout seul
 * là où il s'était arrêté après une coupure, continue appli réduite, et montre sa progression dans les notifications.
 */
object ApkUpdate {
    private fun dir(ctx: Context) = File(ctx.getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS), "updates").apply { mkdirs() }

    fun start(ctx: Context, url: String, fileName: String, title: String): Long {
        val dm = ctx.getSystemService(Context.DOWNLOAD_SERVICE) as DownloadManager
        // Anciennes APK : on fait de la place.
        dir(ctx).listFiles()?.forEach { it.delete() }
        val file = File(dir(ctx), fileName)
        val req = DownloadManager.Request(Uri.parse(url))
            .setTitle(title)
            .setDescription("Mise à jour d’Axis Free")
            .setMimeType("application/vnd.android.package-archive")
            .setNotificationVisibility(DownloadManager.Request.VISIBILITY_VISIBLE)
            .setAllowedOverMetered(true)
            .setAllowedOverRoaming(true)
            .setDestinationUri(Uri.fromFile(file))
        return dm.enqueue(req)
    }

    fun query(ctx: Context, id: Long): Map<String, Any?> {
        val dm = ctx.getSystemService(Context.DOWNLOAD_SERVICE) as DownloadManager
        dm.query(DownloadManager.Query().setFilterById(id)).use { c ->
            if (c == null || !c.moveToFirst()) return mapOf("status" to "missing")
            val status = c.getInt(c.getColumnIndexOrThrow(DownloadManager.COLUMN_STATUS))
            val reason = c.getInt(c.getColumnIndexOrThrow(DownloadManager.COLUMN_REASON))
            val done = c.getLong(c.getColumnIndexOrThrow(DownloadManager.COLUMN_BYTES_DOWNLOADED_SO_FAR))
            val total = c.getLong(c.getColumnIndexOrThrow(DownloadManager.COLUMN_TOTAL_SIZE_BYTES))
            val local = c.getString(c.getColumnIndexOrThrow(DownloadManager.COLUMN_LOCAL_URI))
            return mapOf(
                "status" to when (status) {
                    DownloadManager.STATUS_PENDING -> "pending"
                    DownloadManager.STATUS_RUNNING -> "running"
                    DownloadManager.STATUS_PAUSED -> when (reason) {
                        DownloadManager.PAUSED_WAITING_FOR_NETWORK, DownloadManager.PAUSED_QUEUED_FOR_WIFI -> "waiting-network"
                        else -> "retrying"
                    }
                    DownloadManager.STATUS_SUCCESSFUL -> "done"
                    else -> "failed"
                },
                "reason" to reason,
                "bytes" to done,
                "total" to total,
                "path" to local?.let { Uri.parse(it).path },
            )
        }
    }

    fun cancel(ctx: Context, id: Long) {
        (ctx.getSystemService(Context.DOWNLOAD_SERVICE) as DownloadManager).remove(id)
    }

    /** "ok" (installeur ouvert), "checksum" (fichier abîmé, supprimé) ou "permission" (réglage ouvert). */
    fun install(ctx: Context, path: String, sha256: String?): String {
        val file = File(path)
        if (!file.exists()) return "missing"
        if (!sha256.isNullOrBlank()) {
            val md = MessageDigest.getInstance("SHA-256")
            file.inputStream().use { input ->
                val buf = ByteArray(1 shl 16)
                while (true) {
                    val n = input.read(buf)
                    if (n < 0) break
                    md.update(buf, 0, n)
                }
            }
            val hex = md.digest().joinToString("") { "%02x".format(it) }
            if (!hex.equals(sha256, ignoreCase = true)) {
                file.delete()
                return "checksum"
            }
        }
        if (Build.VERSION.SDK_INT >= 26 && !ctx.packageManager.canRequestPackageInstalls()) {
            ctx.startActivity(
                Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${ctx.packageName}"))
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            )
            return "permission"
        }
        val uri = FileProvider.getUriForFile(ctx, "${ctx.packageName}.update_provider", file)
        ctx.startActivity(
            Intent(Intent.ACTION_VIEW)
                .setDataAndType(uri, "application/vnd.android.package-archive")
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        )
        return "ok"
    }
}
