package com.ballys.chat_app

import android.app.Activity
import android.content.ContentResolver
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import android.util.Log
import android.webkit.MimeTypeMap
import java.io.File

/**
 * "ChatWBee" in other apps' share sheets, as WhatsApp is there: photos,
 * videos, files and text shared from the gallery, WhatsApp, a browser...
 *
 * Copies what was shared into the app's cache while it may still be read
 * (the other app's permission ends with this activity), keeps it in
 * [SharedInbox], then brings the app to the front, which asks which chats
 * to send it to (lib/features/share_in). It shows nothing itself.
 */
class ShareInActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val shared = intent
        if (shared == null || (shared.action != Intent.ACTION_SEND &&
                shared.action != Intent.ACTION_SEND_MULTIPLE)
        ) {
            finish()
            return
        }
        val main = Handler(Looper.getMainLooper())
        Thread {
            val batch = try {
                SharedInbox.copy(this, shared)
            } catch (e: Exception) {
                Log.w(TAG, "Couldn't take what was shared: ${e.message}")
                null
            }
            main.post {
                if (batch != null) SharedInbox.put(batch)
                startActivity(
                    Intent(this, MainActivity::class.java).addFlags(
                        Intent.FLAG_ACTIVITY_NEW_TASK or
                            Intent.FLAG_ACTIVITY_CLEAR_TOP or
                            Intent.FLAG_ACTIVITY_SINGLE_TOP,
                    ),
                )
                finish()
            }
        }.start()
    }

    private companion object {
        const val TAG = "ShareIn"
    }
}

/**
 * What another app shared last, for Dart to take (`chatwbee/shared_in`):
 * `{files: [{path, name, mime, size}], text, tooBig, at}`. Files over
 * 25 MB, which can't be sent (AttachmentRepository.maxBytes), aren't
 * copied: only counted in `tooBig`.
 */
object SharedInbox {
    private const val TAG = "SharedInbox"
    private const val MAX_BYTES = 25L * 1024 * 1024

    /** The most a share sends at once, as WhatsApp allows. */
    private const val MAX_FILES = 30

    /** Batches older than this are let go of when another comes. */
    private const val KEEP_FOR_MS = 60L * 60 * 1000

    private var pending: Map<String, Any?>? = null

    /** Set while Dart can be told (MainActivity). */
    var onArrived: (() -> Unit)? = null

    fun put(batch: Map<String, Any?>) {
        pending = batch
        onArrived?.invoke()
    }

    /** The newest share, which is then no longer pending. */
    fun take(): Map<String, Any?>? {
        val batch = pending
        pending = null
        return batch
    }

    /** Copies what [intent] shares into the cache. Off the main thread. */
    fun copy(activity: Activity, intent: Intent): Map<String, Any?> {
        val root = File(activity.cacheDir, "shared_in")
        forgetOld(root)
        val now = System.currentTimeMillis()
        val folder = File(root, now.toString()).apply { mkdirs() }
        val files = mutableListOf<Map<String, Any?>>()
        var tooBig = 0
        val names = mutableSetOf<String>()
        for (uri in streamsOf(intent).take(MAX_FILES)) {
            if (!canRead(activity, uri)) continue
            val resolver = activity.contentResolver
            val (displayName, declaredSize) = describe(resolver, uri)
            val mime = mimeOf(resolver, uri, intent.type, displayName)
            val name = unique(safeName(displayName, mime), names)
            if (declaredSize != null && declaredSize > MAX_BYTES) {
                tooBig++
                continue
            }
            val file = File(folder, name)
            val size = try {
                copyAtMost(resolver, uri, file)
            } catch (e: Exception) {
                Log.w(TAG, "Couldn't copy a shared file: ${e.message}")
                file.delete()
                continue
            }
            if (size == null) {
                file.delete()
                tooBig++
                continue
            }
            files.add(
                mapOf("path" to file.path, "name" to name, "mime" to mime, "size" to size),
            )
        }
        // A browser's link comes as text: its page's preview says the title.
        val text = intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString() ?: ""
        return mapOf("files" to files, "text" to text, "tooBig" to tooBig, "at" to now)
    }

    @Suppress("DEPRECATION") // The typed getters are Android 13+.
    private fun streamsOf(intent: Intent): List<Uri> {
        val uris = mutableListOf<Uri>()
        if (intent.action == Intent.ACTION_SEND_MULTIPLE) {
            val list = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
            } else {
                intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM)
            }
            list?.let { uris.addAll(it) }
        } else {
            val one = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
            } else {
                intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)
            }
            one?.let { uris.add(it) }
        }
        // Some apps say them only in the clip.
        if (uris.isEmpty()) {
            val clip = intent.clipData
            if (clip != null) {
                for (i in 0 until clip.itemCount) clip.getItemAt(i).uri?.let { uris.add(it) }
            }
        }
        return uris.distinct()
    }

    /**
     * Only what another app gives: never a file of this app's own, e.g.
     * a `file://` path into its data or one of its own providers, which
     * another app could name to have the user send it away.
     */
    private fun canRead(activity: Activity, uri: Uri): Boolean {
        if (uri.scheme != ContentResolver.SCHEME_CONTENT) return false
        val authority = uri.authority ?: return false
        // This app's own providers are always known to it. Another app's
        // may not be (package visibility): it's read if it lets this app.
        val owner = try {
            activity.packageManager.resolveContentProvider(authority, 0)?.packageName
        } catch (e: Exception) {
            null
        }
        return owner != activity.packageName
    }

    private fun describe(resolver: ContentResolver, uri: Uri): Pair<String?, Long?> {
        return try {
            resolver.query(
                uri,
                arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE),
                null,
                null,
                null,
            )?.use { cursor ->
                if (!cursor.moveToFirst()) return@use null to null
                val nameAt = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                val sizeAt = cursor.getColumnIndex(OpenableColumns.SIZE)
                val name = if (nameAt >= 0 && !cursor.isNull(nameAt)) cursor.getString(nameAt) else null
                val size = if (sizeAt >= 0 && !cursor.isNull(sizeAt)) cursor.getLong(sizeAt) else null
                name to size
            } ?: (null to null)
        } catch (e: Exception) {
            null to null
        }
    }

    private fun mimeOf(
        resolver: ContentResolver,
        uri: Uri,
        declared: String?,
        name: String?,
    ): String? {
        val known = try {
            resolver.getType(uri)
        } catch (e: Exception) {
            null
        }
        if (!known.isNullOrBlank() && !known.contains('*')) return known
        val extension = name?.substringAfterLast('.', "")?.lowercase()
        if (!extension.isNullOrEmpty()) {
            MimeTypeMap.getSingleton().getMimeTypeFromExtension(extension)?.let { return it }
        }
        return declared?.takeUnless { it.contains('*') }
    }

    /** A plain file name, with an extension for its type if it has none. */
    private fun safeName(name: String?, mime: String?): String {
        val plain = name
            ?.substringAfterLast('/')
            ?.replace(Regex("[\\\\:*?\"<>|\\u0000-\\u001f]"), "_")
            ?.trim()
            ?.trimStart('.')
            ?.take(120)
        if (!plain.isNullOrEmpty() && plain.contains('.')) return plain
        val extension = mime?.let { MimeTypeMap.getSingleton().getExtensionFromMimeType(it) }
        val base = if (plain.isNullOrEmpty()) "shared" else plain
        return if (extension == null) base else "$base.$extension"
    }

    private fun unique(name: String, taken: MutableSet<String>): String {
        var candidate = name
        var n = 1
        while (!taken.add(candidate.lowercase())) {
            val dot = name.lastIndexOf('.')
            candidate = if (dot > 0) {
                "${name.substring(0, dot)} (${n++})${name.substring(dot)}"
            } else {
                "$name (${n++})"
            }
        }
        return candidate
    }

    /** How many bytes were copied, or `null` once it's over [MAX_BYTES]. */
    private fun copyAtMost(resolver: ContentResolver, uri: Uri, to: File): Long? {
        val input = resolver.openInputStream(uri) ?: throw IllegalStateException("No stream")
        input.use { source ->
            to.outputStream().use { sink ->
                val buffer = ByteArray(64 * 1024)
                var total = 0L
                while (true) {
                    val read = source.read(buffer)
                    if (read < 0) break
                    total += read
                    if (total > MAX_BYTES) return null
                    sink.write(buffer, 0, read)
                }
                return total
            }
        }
    }

    private fun forgetOld(root: File) {
        val now = System.currentTimeMillis()
        root.listFiles()?.forEach { batch ->
            val at = batch.name.toLongOrNull() ?: 0L
            if (now - at > KEEP_FOR_MS) batch.deleteRecursively()
        }
    }
}
