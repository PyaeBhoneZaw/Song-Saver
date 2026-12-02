package com.songsaver.mp3_downloader

import android.media.MediaScannerConnection
import android.os.Handler
import android.os.Looper
import com.yausername.ffmpeg.FFmpeg
import com.yausername.youtubedl_android.YoutubeDL
import com.yausername.youtubedl_android.YoutubeDLRequest
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.io.File
import java.util.concurrent.Executors

/**
 * Bridges the bundled yt-dlp/ffmpeg engine to Flutter.
 *
 * resolve()  --flat-playlist --dump-single-json -> a track list
 * download() --extract-audio --audio-format mp3 -> an MP3 in the cache dir
 *
 * Downloads and extraction run off the UI thread; progress is pushed over an
 * EventChannel keyed by requestId so several queue items can report at once.
 */
class MainActivity : FlutterActivity() {
    private val worker = Executors.newFixedThreadPool(2)
    private val mainHandler = Handler(Looper.getMainLooper())
    private val engineLock = Any()

    @Volatile
    private var engineReady = false

    @Volatile
    private var progressSink: EventChannel.EventSink? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger

        EventChannel(messenger, "songsaver/native/progress").setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    progressSink = events
                }

                override fun onCancel(arguments: Any?) {
                    progressSink = null
                }
            },
        )

        MethodChannel(messenger, "songsaver/native").setMethodCallHandler { call, result ->
            when (call.method) {
                "initialize" -> runAsync(result) { ensureEngine() }

                "resolve" -> {
                    val url = call.argument<String>("url")
                    if (url.isNullOrBlank()) {
                        result.error("bad_args", "A url is required.", null)
                    } else {
                        runAsync(result) { resolve(url) }
                    }
                }

                "download" -> {
                    val url = call.argument<String>("url")
                    val requestId = call.argument<String>("requestId")
                    if (url.isNullOrBlank() || requestId.isNullOrBlank()) {
                        result.error("bad_args", "A url and requestId are required.", null)
                    } else {
                        runAsync(result) { download(url, requestId) }
                    }
                }

                "cancel" -> {
                    val requestId = call.argument<String>("requestId").orEmpty()
                    result.success(YoutubeDL.getInstance().destroyProcessById(requestId))
                }

                "update" -> runAsync(result) { updateEngine() }

                "scanFile" -> {
                    val path = call.argument<String>("path")
                    if (path.isNullOrBlank()) {
                        result.error("bad_args", "A path is required.", null)
                    } else {
                        runAsync(result) { scanFile(path) }
                    }
                }

                else -> result.notImplemented()
            }
        }
    }

    override fun onDestroy() {
        worker.shutdownNow()
        super.onDestroy()
    }

    private fun runAsync(result: MethodChannel.Result, block: () -> Any?) {
        worker.execute {
            try {
                val value = block()
                mainHandler.post { result.success(value) }
            } catch (error: YoutubeDL.CanceledException) {
                mainHandler.post { result.error("cancelled", "Cancelled.", null) }
            } catch (error: Throwable) {
                mainHandler.post { result.error("engine_error", humanize(error), null) }
            }
        }
    }

    private fun humanize(error: Throwable): String {
        val message = error.message?.trim().orEmpty()
        return (message.ifEmpty { error.javaClass.simpleName }).take(500)
    }

    private fun ensureEngine(): Map<String, Any?> {
        if (!engineReady) {
            synchronized(engineLock) {
                if (!engineReady) {
                    YoutubeDL.getInstance().init(applicationContext)
                    FFmpeg.getInstance().init(applicationContext)
                    engineReady = true
                }
            }
        }
        val version = runCatching {
            YoutubeDL.getInstance().version(applicationContext)
        }.getOrNull()
        return mapOf("ready" to true, "version" to version)
    }

    private fun resolve(url: String): Map<String, Any?> {
        ensureEngine()

        val request = YoutubeDLRequest(url)
            .addOption("--dump-single-json")
            .addOption("--flat-playlist")
            .addOption("--skip-download")
            .addOption("--no-warnings")

        val response = YoutubeDL.getInstance().execute(request)
        val json = parseJson(response.out)
            ?: throw IllegalStateException(
                response.err.takeLast(400).ifBlank { "yt-dlp returned no data for that link." },
            )

        val entries = json.optJSONArray("entries")
        val tracks = mutableListOf<Map<String, Any?>>()

        if (entries != null && entries.length() > 0) {
            for (index in 0 until minOf(entries.length(), MAX_TRACKS)) {
                val entry = entries.optJSONObject(index) ?: continue
                val pageUrl = pageUrlOf(entry) ?: continue
                tracks.add(trackOf(entry, pageUrl, index))
            }
        } else {
            val pageUrl = pageUrlOf(json) ?: url
            tracks.add(trackOf(json, pageUrl, 0))
        }

        if (tracks.isEmpty()) {
            throw IllegalStateException("No playable tracks were found behind that link.")
        }

        return mapOf(
            "kind" to if (tracks.size > 1) "playlist" else "track",
            "title" to json.optString("title").ifBlank { "${tracks.size} tracks" },
            "tracks" to tracks,
        )
    }

    private fun download(url: String, requestId: String): Map<String, Any?> {
        ensureEngine()

        val directory = File(cacheDir, "ytdlp").apply { mkdirs() }
        directory.listFiles { file -> file.name.startsWith("$requestId.") }?.forEach { it.delete() }

        val request = YoutubeDLRequest(url)
            .addOption("-f", "bestaudio/best")
            .addOption("--extract-audio")
            .addOption("--audio-format", "mp3")
            .addOption("--audio-quality", "192K")
            .addOption("--no-playlist")
            .addOption("--no-mtime")
            .addOption("-o", File(directory, "$requestId.%(ext)s").absolutePath)

        val response = YoutubeDL.getInstance().execute(request, requestId) { progress, eta, _ ->
            val fraction = (progress / 100.0).coerceIn(0.0, 1.0).toDouble()
            mainHandler.post {
                progressSink?.success(
                    mapOf("id" to requestId, "progress" to fraction, "eta" to eta),
                )
            }
        }

        if (response.exitCode != 0) {
            throw IllegalStateException(
                response.err.takeLast(400).ifBlank { "yt-dlp could not download that track." },
            )
        }

        val produced = directory
            .listFiles { file ->
                file.isFile && file.name.startsWith("$requestId.") && file.length() > 0
            }
            ?.maxByOrNull { it.length() }
            ?: throw IllegalStateException(
                "yt-dlp finished without producing a file. ${response.err.takeLast(300)}",
            )

        return mapOf("path" to produced.absolutePath, "name" to produced.name)
    }

    private fun scanFile(path: String): Map<String, Any?> {
        MediaScannerConnection.scanFile(
            applicationContext,
            arrayOf(path),
            null,
            null,
        )
        return mapOf("ok" to true)
    }

    private fun updateEngine(): Map<String, Any?> {
        ensureEngine()
        val status = YoutubeDL.getInstance()
            .updateYoutubeDL(applicationContext, YoutubeDL.UpdateChannel.STABLE)
        val version = runCatching {
            YoutubeDL.getInstance().version(applicationContext)
        }.getOrNull()
        return mapOf("status" to status.toString(), "version" to version)
    }

    private fun parseJson(output: String): JSONObject? {
        val text = output.trim()
        if (text.isEmpty()) return null
        text.toJsonOrNull()?.let { return it }
        val lastObject = text.lineSequence().lastOrNull { it.trim().startsWith("{") } ?: return null
        return lastObject.toJsonOrNull()
    }

    private fun String.toJsonOrNull(): JSONObject? =
        runCatching { JSONObject(this) }.getOrNull()

    private fun trackOf(info: JSONObject, pageUrl: String, index: Int): Map<String, Any?> {
        val (title, artist) = splitTitleAndArtist(
            info.optString("title"),
            firstNonBlank(info, "artist", "creator", "uploader", "channel"),
        )
        val duration = info.optDouble("duration", 0.0)
        val id = info.optString("id")

        return mapOf(
            "id" to id.ifBlank { "track-$index" },
            "title" to title,
            "artist" to artist,
            "duration" to if (duration > 0) duration.toInt() else null,
            "thumbnail" to thumbnailOf(info),
            "page_url" to pageUrl,
            "download_url" to pageUrl,
        )
    }

    private fun pageUrlOf(info: JSONObject): String? {
        for (key in listOf("webpage_url", "original_url", "url")) {
            val value = info.optString(key)
            if (value.startsWith("http")) return value
        }

        val extractor = info.optString("ie_key").ifBlank { info.optString("extractor_key") }
        val id = info.optString("id")
        if (id.isNotBlank() && extractor.startsWith("youtube", ignoreCase = true)) {
            return "https://www.youtube.com/watch?v=$id"
        }
        return null
    }

    private fun splitTitleAndArtist(rawTitle: String, rawArtist: String): Pair<String, String> {
        var title = rawTitle.replace(WHITESPACE, " ").trim()
        var artist = rawArtist.replace(WHITESPACE, " ").trim()

        if (artist.isEmpty() && title.contains(" - ")) {
            val parts = title.split(" - ", limit = 2)
            if (parts[0].length in 1..60 && parts[1].isNotBlank()) {
                artist = parts[0].trim()
                title = parts[1].trim()
            }
        }
        if (artist.endsWith(" - Topic", ignoreCase = true)) {
            artist = artist.dropLast(" - Topic".length).trim()
        }
        return (title.ifBlank { "Untitled" }) to artist
    }

    private fun firstNonBlank(info: JSONObject, vararg keys: String): String {
        for (key in keys) {
            val value = info.optString(key)
            if (value.isNotBlank() && value != "null") return value
        }
        return ""
    }

    private fun thumbnailOf(info: JSONObject): String? {
        val thumbnails = info.optJSONArray("thumbnails")
        if (thumbnails != null && thumbnails.length() > 0) {
            val url = thumbnails.optJSONObject(thumbnails.length() - 1)?.optString("url")
            if (!url.isNullOrBlank()) return url
        }
        val single = info.optString("thumbnail")
        return if (single.isNotBlank() && single != "null") single else null
    }

    private companion object {
        const val MAX_TRACKS = 100
        val WHITESPACE = Regex("\\s+")
    }
}
