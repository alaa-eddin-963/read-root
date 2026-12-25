package com.readroot.app

import android.content.ContentResolver
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.util.concurrent.Executors

/**
 * PDFs other apps hand over with "Open with" (ACTION_VIEW) or "Share"
 * (ACTION_SEND, ACTION_SEND_MULTIPLE).
 *
 * They wait here until the Dart side takes them, so none is missed while the
 * app is starting: `arrived` (to Dart) says there is something new, `take`
 * returns what is waiting, and `copy` copies one into a private file. The
 * files are read right away; access to them is only lent to this activity.
 */
class IncomingPdfs(private val resolver: ContentResolver) {
    private val waiting = mutableListOf<Uri>()
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var channel: MethodChannel? = null

    fun attach(messenger: BinaryMessenger) {
        channel = MethodChannel(messenger, "readroot/incoming").also {
            it.setMethodCallHandler { call, result ->
                when (call.method) {
                    "take" -> {
                        val uris = waiting.toList()
                        waiting.clear()
                        run(result) { uris.map(::describe) }
                    }
                    "copy" -> {
                        val uri = Uri.parse(call.argument<String>("uri")!!)
                        val to = File(call.argument<String>("to")!!)
                        val maxBytes = call.argument<Number>("maxBytes")!!.toLong()
                        run(result) { copy(uri, to, maxBytes) }
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    /** Queues the PDFs of [intent], if it carries any. */
    fun offer(intent: Intent?) {
        val uris = when (intent?.action) {
            Intent.ACTION_VIEW -> listOfNotNull(intent.data)
            Intent.ACTION_SEND -> listOfNotNull(stream(intent))
            Intent.ACTION_SEND_MULTIPLE -> streams(intent)
            else -> emptyList()
        // Never file: paths, which could point at this app's own files.
        }.filter { it.scheme == ContentResolver.SCHEME_CONTENT }
        if (uris.isEmpty()) return
        waiting += uris
        channel?.invokeMethod("arrived", null)
    }

    fun close() {
        channel?.setMethodCallHandler(null)
        channel = null
        worker.shutdown()
    }

    @Suppress("DEPRECATION")
    private fun stream(intent: Intent): Uri? =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
        } else {
            intent.getParcelableExtra(Intent.EXTRA_STREAM) as? Uri
        }

    @Suppress("DEPRECATION")
    private fun streams(intent: Intent): List<Uri> =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
        } else {
            intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM)
        }.orEmpty().filterNotNull()

    /** Name and size as the other app reports them; both may be unknown. */
    private fun describe(uri: Uri): Map<String, Any?> {
        var name: String? = null
        var size: Long? = null
        try {
            resolver.query(
                uri,
                arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE),
                null,
                null,
                null,
            )?.use { c ->
                if (c.moveToFirst()) {
                    val n = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    val s = c.getColumnIndex(OpenableColumns.SIZE)
                    if (n >= 0 && !c.isNull(n)) name = c.getString(n)
                    if (s >= 0 && !c.isNull(s)) size = c.getLong(s).takeIf { it > 0 }
                }
            }
        } catch (_: Exception) {
            // Not every provider answers; the copy still tells if it is readable.
        }
        return mapOf("uri" to uri.toString(), "name" to name, "size" to size)
    }

    private fun copy(uri: Uri, to: File, maxBytes: Long) {
        val input = resolver.openInputStream(uri) ?: throw IOException("No data")
        input.use { source ->
            to.outputStream().use { out ->
                val buffer = ByteArray(256 * 1024)
                var total = 0L
                while (true) {
                    val n = source.read(buffer)
                    if (n < 0) break
                    total += n
                    if (total > maxBytes) throw TooLarge()
                    out.write(buffer, 0, n)
                }
            }
        }
    }

    /** Runs [body] off the main thread and answers [result] with its value. */
    private fun run(result: MethodChannel.Result, body: () -> Any?) {
        worker.execute {
            val answer: () -> Unit = try {
                val value = body().takeIf { it != Unit }
                ({ result.success(value) })
            } catch (_: TooLarge) {
                ({ result.error("too_large", null, null) })
            } catch (e: Exception) {
                // Any provider can fail in its own way (SecurityException, ...).
                ({ result.error("unreadable", e.toString(), null) })
            }
            main.post(answer)
        }
    }

    private class TooLarge : Exception()
}
