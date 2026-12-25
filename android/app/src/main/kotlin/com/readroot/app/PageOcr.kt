package com.readroot.app

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.os.Process
import android.util.Log
import com.googlecode.tesseract.android.TessBaseAPI
import com.googlecode.tesseract.android.TessBaseAPI.PageIteratorLevel
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException

/**
 * Reads the text of a scanned page (`readroot/ocr`) with Tesseract, on the
 * device. The Arabic and English models ship in the APK (assets/tessdata).
 * Pages are read one at a time on a background thread.
 */
class PageOcr(private val context: Context) {
    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor { job ->
        Thread({
            Process.setThreadPriority(Process.THREAD_PRIORITY_BACKGROUND)
            job.run()
        }, "page-ocr")
    }
    private var channel: MethodChannel? = null

    /** Only touched on [worker]. */
    private var tesseract: TessBaseAPI? = null

    fun attach(messenger: BinaryMessenger) {
        channel = MethodChannel(messenger, "readroot/ocr").also {
            it.setMethodCallHandler { call, result ->
                when (call.method) {
                    "available" -> result.success(true)
                    "read" -> {
                        val pixels = call.argument<ByteArray>("pixels")!!
                        val width = call.argument<Int>("width")!!
                        val height = call.argument<Int>("height")!!
                        val dpi = call.argument<Int>("dpi")!!
                        try {
                            worker.execute { answer(result) { read(pixels, width, height, dpi) } }
                        } catch (_: RejectedExecutionException) {
                            result.error("closed", null, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    fun close() {
        channel?.setMethodCallHandler(null)
        channel = null
        try {
            worker.execute {
                tesseract?.recycle()
                tesseract = null
            }
        } catch (_: RejectedExecutionException) {
            // Closed before.
        }
        worker.shutdown()
    }

    private fun answer(result: MethodChannel.Result, work: () -> Any) {
        val outcome = try {
            Result.success(work())
        } catch (e: Exception) {
            Result.failure(e)
        } catch (e: LinkageError) { // no native library for this processor
            Result.failure(e)
        } catch (e: OutOfMemoryError) {
            Result.failure(e)
        }
        main.post {
            outcome.fold(
                { result.success(it) },
                {
                    Log.w(TAG, "Page not read", it)
                    result.error("failed", it.toString(), null)
                },
            )
        }
    }

    /**
     * The words of a BGRA image in reading order, each as
     * [text, left, top, right, bottom, starts a line], in pixels.
     */
    private fun read(bgra: ByteArray, width: Int, height: Int, dpi: Int): List<List<Any>> {
        val api = tesseract ?: open().also { tesseract = it }
        try {
            api.setImage(grey(bgra, width, height), width, height, 1, width)
            api.setVariable("user_defined_dpi", dpi.toString())
            api.getUTF8Text() // this is what reads the page
            val it = api.resultIterator ?: return emptyList()
            val words = ArrayList<List<Any>>()
            try {
                it.begin()
                var newLine = true
                do {
                    if (it.isAtBeginningOf(PageIteratorLevel.RIL_TEXTLINE)) newLine = true
                    val text = it.getUTF8Text(PageIteratorLevel.RIL_WORD)?.trim()
                    if (text.isNullOrEmpty()) continue
                    // Pictures and stains come out as unlikely words.
                    if (it.confidence(PageIteratorLevel.RIL_WORD) < MIN_CONFIDENCE) continue
                    val b = it.getBoundingBox(PageIteratorLevel.RIL_WORD)
                    words.add(listOf(text, b[0], b[1], b[2], b[3], newLine))
                    newLine = false
                } while (it.next(PageIteratorLevel.RIL_WORD))
            } finally {
                it.delete()
            }
            return words
        } finally {
            api.clear()
        }
    }

    private fun open(): TessBaseAPI {
        val dir = models()
        val api = TessBaseAPI()
        if (!api.init(dir.path, "ara+eng", TessBaseAPI.OEM_LSTM_ONLY)) {
            api.recycle()
            throw IOException("Tesseract did not start")
        }
        api.pageSegMode = TessBaseAPI.PageSegMode.PSM_AUTO
        return api
    }

    /** Tesseract reads its models from files, so they are copied out once. */
    private fun models(): File {
        val base = File(context.noBackupFilesDir, "ocr")
        val dir = File(base, "tessdata").apply { mkdirs() }
        for (name in MODELS) {
            val file = File(dir, name)
            if (file.exists()) continue
            val part = File(dir, "$name.part")
            context.assets.open("tessdata/$name").use { from ->
                part.outputStream().use { from.copyTo(it) }
            }
            if (!part.renameTo(file)) throw IOException("Could not store $name")
        }
        return base
    }

    private fun grey(bgra: ByteArray, width: Int, height: Int): ByteArray {
        val out = ByteArray(width * height)
        var p = 0
        for (i in out.indices) {
            val b = bgra[p].toInt() and 0xFF
            val g = bgra[p + 1].toInt() and 0xFF
            val r = bgra[p + 2].toInt() and 0xFF
            out[i] = ((r * 77 + g * 150 + b * 29) shr 8).toByte()
            p += 4
        }
        return out
    }

    private companion object {
        const val TAG = "PageOcr"
        const val MIN_CONFIDENCE = 40f
        val MODELS = listOf("ara.traineddata", "eng.traineddata")
    }
}
