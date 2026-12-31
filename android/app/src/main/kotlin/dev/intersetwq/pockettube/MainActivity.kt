package dev.intersetwq.pockettube

import android.Manifest
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.github.intersetwq.droidpy.runtime.DroidpyDiagnostics
import io.github.intersetwq.droidpy.runtime.DroidpyPlatform
import dev.intersetwq.pockettube.core.DroidpyClipboard
import dev.intersetwq.pockettube.core.DroidpyDevice
import dev.intersetwq.pockettube.core.DroidpyDocuments
import dev.intersetwq.pockettube.core.DroidpyException
import dev.intersetwq.pockettube.core.DroidpyFiles
import dev.intersetwq.pockettube.core.DroidpyForegroundService
import dev.intersetwq.pockettube.core.DroidpyMedia
import dev.intersetwq.pockettube.core.DroidpyNotifications
import dev.intersetwq.pockettube.core.DroidpyPermissions
import dev.intersetwq.pockettube.core.YtdlpClient
import dev.intersetwq.pockettube.core.YtdlpCore
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.security.SecureRandom
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL = "dev.intersetwq.pockettube/native"
        private const val TAG = "PocketTubeNative"
        private const val REQUEST_POST_NOTIFICATIONS = 4201
        private const val REQUEST_COOKIES = 4202
        private const val REQUEST_EXPORT = 4203
        private const val STATUS_CHANNEL_ID = "pockettube_status"
        private const val STATUS_NOTIFICATION_ID = 5501
        private const val HOST_NAME = "pockettube"

        // The Python core lives in process-global module state, so its port and
        // token must outlive individual Activity instances. A static executor
        // also serializes concurrent startCore calls across recreations.
        private val executor = Executors.newSingleThreadExecutor()

        @Volatile
        private var corePort: Int? = null

        @Volatile
        private var coreToken: String? = null
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private lateinit var playerHost: NativePlayerHost
    private var pendingCookiesResult: MethodChannel.Result? = null
    private var pendingExportResult: MethodChannel.Result? = null
    private var pendingExportFile: File? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        DroidpyForegroundService.setCancelListener { jobId -> cancelCoreJob(jobId) }
        playerHost = NativePlayerHost(applicationContext, flutterEngine.renderer)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "startCore" -> startCore(result)
                    "openFile" -> openFile(
                        call.argument<String>("name"),
                        call.argument<String>("mime"),
                        result,
                    )
                    "shareFile" -> shareFile(
                        call.argument<String>("name"),
                        call.argument<String>("mime"),
                        call.argument<String>("title"),
                        result,
                    )
                    "startForeground" -> startForeground(
                        call.argument<String>("jobId"),
                        call.argument<String>("title"),
                        call.argument<String>("text"),
                        result,
                    )
                    "updateForeground" -> updateForeground(
                        call.argument<String>("jobId"),
                        call.argument<String>("title"),
                        call.argument<String>("text"),
                        result,
                    )
                    "stopForeground" -> stopForeground(result)
                    "readClipboard" -> result.success(
                        DroidpyClipboard.getText(applicationContext) ?: "",
                    )
                    "copyText" -> result.success(
                        DroidpyClipboard.copyText(
                            applicationContext,
                            call.argument<String>("text") ?: "",
                        ),
                    )
                    "shareText" -> result.success(
                        DroidpyClipboard.shareText(
                            applicationContext,
                            call.argument<String>("text") ?: "",
                            call.argument<String>("title"),
                            call.argument<String>("mime") ?: "text/plain",
                        ),
                    )
                    "deviceInfo" -> result.success(deviceInfo())
                    "runtimeInfo" -> runtimeInfo(result)
                    "importCookies" -> importCookies(result)
                    "exportFile" -> exportFile(
                        call.argument<String>("name"),
                        call.argument<String>("mime"),
                        result,
                    )
                    "extractorCatalog" -> extractorCatalog(
                        call.argument<String>("query") ?: "",
                        (call.argument<Any>("limit") as? Number)?.toInt() ?: 12,
                        result,
                    )
                    "hostPing" -> hostPing(
                        call.argument<String>("message") ?: "",
                        result,
                    )
                    "sendTestNotification" -> sendTestNotification(
                        call.argument<String>("title") ?: "PocketTube",
                        call.argument<String>("text") ?: "Python and yt-dlp are ready.",
                        result,
                    )
                    "playerOpen" -> playerOpen(
                        call.argument<String>("name"),
                        call.argument<Boolean>("autoplay") ?: true,
                        call.argument<Boolean>("video") ?: true,
                        result,
                    )
                    "playerPlay" -> {
                        playerHost.play()
                        result.success(true)
                    }
                    "playerPause" -> {
                        playerHost.pause()
                        result.success(true)
                    }
                    "playerSeek" -> {
                        val positionMs =
                            (call.argument<Any>("positionMs") as? Number)?.toLong() ?: 0L
                        playerHost.seekTo(positionMs)
                        result.success(true)
                    }
                    "playerState" -> result.success(playerHost.state())
                    "playerClose" -> {
                        playerHost.close()
                        result.success(true)
                    }
                    "mergeCapabilities" -> result.success(
                        mapOf(
                            "supportedVideoMimes" to
                                MediaMerger.supportedVideoMimes(cacheDir),
                        ),
                    )
                    else -> result.notImplemented()
                }
            }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (DroidpyPlatform.handleActivityResult(this, requestCode, resultCode, data)) {
            return
        }
        if (DroidpyDocuments.handleActivityResult(this, requestCode, resultCode, data)) {
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        DroidpyPermissions.handleResult(this, requestCode, permissions, grantResults)
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }

    /**
     * Boots the embedded ytdlp_core Python service on a worker thread and
     * returns {port, token} for the loopback HTTP API.
     */
    private fun startCore(result: MethodChannel.Result) {
        val readyPort = corePort
        if (readyPort != null) {
            result.success(mapOf("port" to readyPort, "token" to coreToken))
            return
        }
        executor.execute {
            try {
                val existingPort = corePort
                if (existingPort != null) {
                    mainHandler.post {
                        result.success(mapOf("port" to existingPort, "token" to coreToken))
                    }
                    return@execute
                }
                registerHostCallbacks()
                val token = randomToken()
                val dataDir = File(filesDir, "ytdlp").absolutePath
                val started = YtdlpCore.start(applicationContext, dataDir, token)
                corePort = started
                coreToken = token
                mainHandler.post { result.success(mapOf("port" to started, "token" to token)) }
            } catch (error: Throwable) {
                mainHandler.post {
                    result.error(
                        "core_start_failed",
                        error.message ?: error.toString(),
                        error.stackTraceToString(),
                    )
                }
            }
        }
    }

    private fun startForeground(
        jobId: String?,
        title: String?,
        text: String?,
        result: MethodChannel.Result,
    ) {
        val started = DroidpyForegroundService.start(
            applicationContext,
            jobId ?: "",
            title ?: "Downloading",
            text ?: "Running in background",
        )
        if (Build.VERSION.SDK_INT >= 33 &&
            !DroidpyPermissions.has(this, Manifest.permission.POST_NOTIFICATIONS)
        ) {
            try {
                DroidpyPermissions.request(
                    this,
                    Manifest.permission.POST_NOTIFICATIONS,
                    REQUEST_POST_NOTIFICATIONS,
                ) { _, _, _ -> }
            } catch (_: Throwable) {
                // A rejected permission request does not prevent the service from running.
            }
        }
        result.success(started)
    }

    private fun updateForeground(
        jobId: String?,
        title: String?,
        text: String?,
        result: MethodChannel.Result,
    ) {
        result.success(
            DroidpyForegroundService.update(
                applicationContext,
                jobId ?: "",
                title ?: "Downloading",
                text ?: "Running in background",
            ),
        )
    }

    private fun stopForeground(result: MethodChannel.Result) {
        DroidpyForegroundService.stop(applicationContext)
        result.success(true)
    }

    private fun cancelCoreJob(jobId: String) {
        val port = corePort ?: return
        val token = coreToken ?: return
        executor.execute {
            var connection: HttpURLConnection? = null
            try {
                connection = URL("http://127.0.0.1:$port/api/v1/jobs/$jobId/cancel")
                    .openConnection() as HttpURLConnection
                connection.requestMethod = "POST"
                connection.connectTimeout = 5000
                connection.readTimeout = 5000
                connection.setRequestProperty("Authorization", "Bearer $token")
                connection.responseCode
            } catch (_: Throwable) {
                // The service may already be stopped; the notification still closes.
            } finally {
                connection?.disconnect()
            }
        }
    }

    private fun randomToken(): String {
        val bytes = ByteArray(24)
        SecureRandom().nextBytes(bytes)
        return bytes.joinToString("") { "%02x".format(it) }
    }

    private fun resolveDownload(name: String?): File {
        if (name.isNullOrEmpty() || name.contains('/') || name.contains('\\')) {
            throw IllegalArgumentException("Invalid file name")
        }
        val dir = File(filesDir, "ytdlp/downloads").canonicalFile
        val file = File(dir, name).canonicalFile
        if (file.parentFile != dir || !file.isFile) {
            throw IllegalArgumentException("File is not available")
        }
        return file
    }

    private fun playerOpen(
        name: String?,
        autoplay: Boolean,
        video: Boolean,
        result: MethodChannel.Result,
    ) {
        try {
            val file = resolveDownload(name)
            result.success(playerHost.open(file, autoplay, video))
        } catch (error: Throwable) {
            result.error("player_open_failed", error.message ?: error.toString(), null)
        }
    }

    private fun openFile(name: String?, mime: String?, result: MethodChannel.Result) {
        try {
            val file = resolveDownload(name)
            val type = if (mime.isNullOrBlank()) "*/*" else mime
            if (!DroidpyFiles.openFile(this, file, type)) {
                result.error("no_handler", "No app on this device can open this file type.", null)
            } else {
                result.success(true)
            }
        } catch (error: Throwable) {
            result.error("open_failed", error.message ?: error.toString(), null)
        }
    }

    private fun shareFile(name: String?, mime: String?, title: String?, result: MethodChannel.Result) {
        try {
            val file = resolveDownload(name)
            val type = if (mime.isNullOrBlank()) "*/*" else mime
            if (!DroidpyFiles.shareFile(this, file, type, title)) {
                result.error("no_handler", "No app on this device can share files.", null)
            } else {
                result.success(true)
            }
        } catch (error: Throwable) {
            result.error("share_failed", error.message ?: error.toString(), null)
        }
    }

    private fun errorMessage(error: Throwable): String = when (error) {
        is DroidpyException -> listOfNotNull(
            error.pythonType.takeIf { it.isNotBlank() },
            error.pythonMessage.takeIf { it.isNotBlank() },
        ).joinToString(": ").ifBlank { error.message ?: "Python error" }
        else -> error.message ?: error.toString()
    }

    private fun registerHostCallbacks() {
        if (DroidpyPlatform.hasHost(HOST_NAME)) {
            return
        }
        try {
            DroidpyPlatform.registerHost(HOST_NAME) { method, args ->
                when (method) {
                    "ping" -> "Java host pong from ${Build.MANUFACTURER} ${Build.MODEL}: " +
                        (args.firstOrNull()?.toString() ?: "")
                    "engine_started" -> {
                        Log.i(TAG, "Python host event engine_started=${args.firstOrNull()}")
                        true
                    }
                    "download_started" -> {
                        Log.i(TAG, "Python host event download_started=${args.getOrNull(1)}")
                        true
                    }
                    "download_finished" -> {
                        Log.i(TAG, "Python host event download_finished=${args.getOrNull(1)}")
                        true
                    }
                    "merge_media" -> {
                        val videoPath = args.getOrNull(0)?.toString()
                            ?: throw IllegalArgumentException("video path is required")
                        val audioPath = args.getOrNull(1)?.toString()
                            ?: throw IllegalArgumentException("audio path is required")
                        val outputPath = args.getOrNull(2)?.toString()
                            ?: throw IllegalArgumentException("output path is required")
                        val root = File(filesDir, "ytdlp/downloads").canonicalFile
                        fun privateFile(path: String, mustExist: Boolean): File {
                            val file = File(path).canonicalFile
                            if (file.parentFile != root) {
                                throw IllegalArgumentException("Invalid media path")
                            }
                            if (mustExist && !file.isFile) {
                                throw IllegalArgumentException("Media file is not available")
                            }
                            return file
                        }
                        val video = privateFile(videoPath, true)
                        val audio = privateFile(audioPath, true)
                        val output = privateFile(outputPath, false)
                        MediaMerger.merge(video, audio, output)
                        true
                    }
                    else -> throw IllegalArgumentException("unknown host method: $method")
                }
            }
        } catch (error: Throwable) {
            Log.w(TAG, "host callback registration skipped: ${error.message}")
        }
    }

    private fun deviceInfo(): Map<String, Any?> = mapOf(
        "model" to DroidpyDevice.deviceModel(),
        "manufacturer" to Build.MANUFACTURER,
        "android" to Build.VERSION.RELEASE,
        "sdkInt" to Build.VERSION.SDK_INT,
        "network" to DroidpyDevice.networkType(applicationContext),
        "battery" to DroidpyDevice.batteryLevel(applicationContext),
        "charging" to DroidpyDevice.isCharging(applicationContext),
        "appVersion" to DroidpyDevice.appVersion(applicationContext),
        "appVersionCode" to DroidpyDevice.appVersionCode(applicationContext),
        "notificationsAllowed" to DroidpyForegroundService.notificationsAllowed(this),
    )

    private fun runtimeInfo(result: MethodChannel.Result) {
        executor.execute {
            try {
                val report = DroidpyDiagnostics.formatReport(YtdlpCore.version())
                val coreJson = YtdlpCore.diagnostics()
                val typedVersion = YtdlpClient.ytDlpVersion()
                val payload = mapOf(
                    "report" to report,
                    "coreJson" to coreJson,
                    "typedYtDlpVersion" to typedVersion,
                    "typedInitialized" to YtdlpClient.isInitialized(),
                    "openHandles" to YtdlpClient.openHandleCount(),
                )
                mainHandler.post { result.success(payload) }
            } catch (error: Throwable) {
                mainHandler.post {
                    result.error("runtime_info_failed", errorMessage(error), error.stackTraceToString())
                }
            }
        }
    }

    private fun extractorCatalog(query: String, limit: Int, result: MethodChannel.Result) {
        executor.execute {
            try {
                val count = YtdlpClient.extractorCount()
                val matches = YtdlpClient.searchExtractors(query, limit.toLong()).map {
                    mapOf("name" to it.name, "description" to it.description)
                }
                mainHandler.post {
                    result.success(mapOf("count" to count, "matches" to matches))
                }
            } catch (error: Throwable) {
                mainHandler.post {
                    result.error("catalog_failed", errorMessage(error), error.stackTraceToString())
                }
            }
        }
    }

    private fun hostPing(message: String, result: MethodChannel.Result) {
        executor.execute {
            try {
                val reply = YtdlpClient.hostPing(message)
                mainHandler.post { result.success(reply) }
            } catch (error: Throwable) {
                mainHandler.post {
                    result.error("host_ping_failed", errorMessage(error), error.stackTraceToString())
                }
            }
        }
    }

    private fun sendTestNotification(title: String, text: String, result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT >= 33 &&
            !DroidpyPermissions.has(this, Manifest.permission.POST_NOTIFICATIONS)
        ) {
            try {
                DroidpyPermissions.request(
                    this,
                    Manifest.permission.POST_NOTIFICATIONS,
                    REQUEST_POST_NOTIFICATIONS,
                ) { _, _, _ -> }
            } catch (_: Throwable) {
                // The notification helper reports whether it could be posted.
            }
        }
        val channel = DroidpyNotifications.createChannel(
            applicationContext,
            STATUS_CHANNEL_ID,
            "PocketTube status",
            "default",
        )
        val sent = DroidpyNotifications.notify(
            applicationContext,
            STATUS_CHANNEL_ID,
            STATUS_NOTIFICATION_ID,
            title,
            text,
        )
        result.success(
            mapOf(
                "channel" to channel,
                "sent" to sent,
                "allowed" to DroidpyForegroundService.notificationsAllowed(this),
            ),
        )
    }

    private fun importCookies(result: MethodChannel.Result) {
        if (pendingCookiesResult != null) {
            result.error("busy", "A cookies file picker is already open.", null)
            return
        }
        pendingCookiesResult = result
        try {
            val started = DroidpyDocuments.pickDocument(
                this,
                REQUEST_COOKIES,
                "text/*",
                object : DroidpyDocuments.DocumentCallback {
                    override fun onResult(uri: Uri?, name: String?, error: String?) {
                        handleCookiesPicked(uri, name, error)
                    }
                },
            )
            if (!started) {
                pendingCookiesResult = null
                result.error("picker_unavailable", "Could not open the document picker.", null)
            }
        } catch (error: Throwable) {
            pendingCookiesResult = null
            result.error("picker_failed", error.message ?: error.toString(), null)
        }
    }

    private fun handleCookiesPicked(uri: Uri?, name: String?, error: String?) {
        val pending = pendingCookiesResult ?: return
        pendingCookiesResult = null
        if (uri == null) {
            if (error == null || error == "cancelled") {
                pending.success(mapOf("cancelled" to true))
            } else {
                pending.error("picker_failed", error, null)
            }
            return
        }
        executor.execute {
            try {
                val target = File(filesDir, "ytdlp/cookies.txt")
                target.parentFile?.mkdirs()
                val bytes = DroidpyDocuments.copyToFile(applicationContext, uri, target)
                if (bytes <= 0L) {
                    target.delete()
                    mainHandler.post {
                        pending.error("empty_cookies", "The selected cookies file is empty.", null)
                    }
                    return@execute
                }
                if (bytes > 5L * 1024 * 1024) {
                    target.delete()
                    mainHandler.post {
                        pending.error(
                            "cookies_too_large",
                            "cookies.txt must be smaller than 5 MB.",
                            null,
                        )
                    }
                    return@execute
                }
                mainHandler.post {
                    pending.success(
                        mapOf(
                            "cancelled" to false,
                            "name" to (name ?: "cookies.txt"),
                            "bytes" to bytes,
                        ),
                    )
                }
            } catch (error: Throwable) {
                mainHandler.post {
                    pending.error("copy_failed", error.message ?: error.toString(), null)
                }
            }
        }
    }

    private fun exportFile(name: String?, mime: String?, result: MethodChannel.Result) {
        val file = try {
            resolveDownload(name)
        } catch (error: Throwable) {
            result.error("file_unavailable", error.message ?: error.toString(), null)
            return
        }
        val type = if (mime.isNullOrBlank()) "application/octet-stream" else mime.trim()
        if (Build.VERSION.SDK_INT >= 29 && (type.startsWith("video/") || type.startsWith("image/"))) {
            executor.execute {
                try {
                    if (type.startsWith("video/")) {
                        val uri = DroidpyMedia.saveVideo(
                            applicationContext,
                            file,
                            file.name,
                            "PocketTube",
                        )
                        mainHandler.post {
                            result.success(
                                mapOf(
                                    "cancelled" to false,
                                    "mode" to "media_store",
                                    "uri" to uri.toString(),
                                    "location" to "Movies/PocketTube",
                                ),
                            )
                        }
                    } else {
                        val uri = DroidpyMedia.saveImage(
                            applicationContext,
                            file,
                            file.name,
                            "PocketTube",
                        )
                        mainHandler.post {
                            result.success(
                                mapOf(
                                    "cancelled" to false,
                                    "mode" to "media_store",
                                    "uri" to uri.toString(),
                                    "location" to "Pictures/PocketTube",
                                ),
                            )
                        }
                    }
                } catch (error: Throwable) {
                    mainHandler.post {
                        result.error("export_failed", error.message ?: error.toString(), null)
                    }
                }
            }
            return
        }
        if (pendingExportResult != null) {
            result.error("busy", "An export picker is already open.", null)
            return
        }
        pendingExportResult = result
        pendingExportFile = file
        try {
            val started = DroidpyDocuments.createDocument(
                this,
                REQUEST_EXPORT,
                file.name,
                type,
                object : DroidpyDocuments.DocumentCallback {
                    override fun onResult(uri: Uri?, name: String?, error: String?) {
                        handleExportPicked(uri, error)
                    }
                },
            )
            if (!started) {
                pendingExportResult = null
                pendingExportFile = null
                result.error("picker_unavailable", "Could not open the document picker.", null)
            }
        } catch (error: Throwable) {
            pendingExportResult = null
            pendingExportFile = null
            result.error("picker_failed", error.message ?: error.toString(), null)
        }
    }

    private fun handleExportPicked(uri: Uri?, error: String?) {
        val pending = pendingExportResult ?: return
        val file = pendingExportFile
        pendingExportResult = null
        pendingExportFile = null
        if (uri == null || file == null) {
            if (error == null || error == "cancelled") {
                pending.success(mapOf("cancelled" to true))
            } else {
                pending.error("picker_failed", error, null)
            }
            return
        }
        executor.execute {
            try {
                val bytes = DroidpyDocuments.copyFromFile(applicationContext, file, uri)
                mainHandler.post {
                    pending.success(
                        mapOf(
                            "cancelled" to false,
                            "mode" to "document",
                            "uri" to uri.toString(),
                            "location" to "Selected folder",
                            "bytes" to bytes,
                        ),
                    )
                }
            } catch (error: Throwable) {
                mainHandler.post {
                    pending.error("export_failed", error.message ?: error.toString(), null)
                }
            }
        }
    }
}
