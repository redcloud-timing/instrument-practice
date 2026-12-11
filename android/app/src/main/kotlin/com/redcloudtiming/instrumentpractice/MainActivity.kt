package com.redcloudtiming.instrumentpractice

import android.Manifest
import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.MediaPlayer
import android.media.ToneGenerator
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.io.File
import java.util.UUID

class MainActivity : FlutterActivity() {
    private var metronomeChannel: MethodChannel? = null
    private var practiceUiVisible = false
    private val metronomeChannelName = "flute_practice/metronome"
    private val documentsChannelName = "flute_practice/documents"
    private val pitchTraceChannelName = "flute_practice/pitch_trace"
    private val pitchTraceEventChannelName = "flute_practice/pitch_trace_events"
    private val pickDocumentRequestCode = 4701
    private val pickImageRequestCode = 4702
    private val pitchTracePermissionRequestCode = 4801
    private val saveRecordingRequestCode = 4802
    private val importRecordingRequestCode = 4803
    private val metronomeNotificationRequestCode = 4804
    private var pendingRecordingImport: MethodChannel.Result? = null
    private var pendingPickResult: MethodChannel.Result? = null
    private var pendingRecordingSave: Pair<File, MethodChannel.Result>? = null
    private var pendingPitchTraceStartResult: MethodChannel.Result? = null
    private var pendingPitchTraceMinFrequency = 80.0
    private var pendingPitchTraceMaxFrequency = 2200.0
    private var pendingPitchTraceWindowSize = 2048
    private var pendingPitchTraceOverlapRatio = 0.5
    private var pitchTraceEventSink: EventChannel.EventSink? = null
    private var mediaPlayer: MediaPlayer? = null
    private var playbackSeekPositionMs: Int? = null
    private var reportStartAfterSeek = false
    private val playbackHandler = Handler(Looper.getMainLooper())
    @Volatile
    private var playbackGeneration = 0L
    private var reportPlaybackActive = false
    private var reportPlaybackFile: File? = null
    private var pitchTraceChannel: MethodChannel? = null
    private var referencePiano: ReferencePianoPlayer? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        AiCredentials(applicationContext, flutterEngine.dartExecutor.binaryMessenger)

        referencePiano = ReferencePianoPlayer(this).also { player ->
            MethodChannel(
                flutterEngine.dartExecutor.binaryMessenger,
                "flute_practice/reference_piano"
            ).setMethodCallHandler(player)
        }

        val messenger = flutterEngine.dartExecutor.binaryMessenger
        MethodChannel(
            messenger,
            "flute_practice/recording_report",
            StandardMethodCodec.INSTANCE,
            messenger.makeBackgroundTaskQueue()
        ).setMethodCallHandler { call, result ->
            if (call.method != "analyze") {
                result.notImplemented()
            } else {
                try {
                    val path = requireNotNull(call.argument<String>("path"))
                    val file = File(path).canonicalFile
                    require(file.parentFile == File(filesDir, "recordings").canonicalFile && file.isFile)
                    val minHz = (call.argument<Double>("minHz") ?: 125.0).coerceIn(125.0, 4100.0)
                    val maxHz = (call.argument<Double>("maxHz") ?: 4200.0).coerceIn(minHz + 50, 4200.0)
                    val useStereoMelody = call.argument<Boolean>("stereoMelody") != false
                    result.success(RecordingReportWav.analyze(file, minHz, maxHz, useStereoMelody))
                } catch (_: Exception) {
                    result.error("REPORT_AUDIO", "无法分析这份录音。", null)
                }
            }
        }

        val metronome = MethodChannel(messenger, metronomeChannelName)
        metronomeChannel = metronome
        MetronomePlaybackService.onTick = { if (practiceUiVisible) metronome.invokeMethod("onTick", it) }
        MetronomePlaybackService.onEnded = { metronome.invokeMethod("onEnded", it) }
        metronome.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "start", "update" -> {
                        val roles = requireNotNull(call.argument<List<List<String>>>("roles"))
                        require(roles.isNotEmpty() && roles.all { it.isNotEmpty() })
                        val ramp = call.argument<Map<String, Int>>("ramp")?.let {
                            val start = requireNotNull(it["startBpm"]).coerceIn(10, 600)
                            val target = requireNotNull(it["targetBpm"]).coerceIn(start, 600)
                            MetronomeClock.Ramp(
                                requireNotNull(it["id"]), start, target,
                                requireNotNull(it["stepBpm"]).coerceIn(1, 600),
                                requireNotNull(it["barsPerStep"]).coerceIn(1, 999)
                            )
                        }
                        val pattern = MetronomeClock.Pattern(
                            session = requireNotNull(call.argument<Int>("session")),
                            bpm = (call.argument<Int>("bpm") ?: 80).coerceIn(10, 600),
                            roles = roles,
                            style = call.argument<String>("soundStyle") ?: "classic",
                            vibrate = call.argument<Boolean>("vibrate") ?: false,
                            ramp = ramp
                        )
                        if (call.method == "start") {
                            MetronomePlaybackService.start(this, pattern)
                            runCatching { requestMetronomeNotification() }
                        } else {
                            MetronomePlaybackService.update(pattern)
                        }
                        result.success(null)
                    }
                    "stop" -> {
                        MetronomePlaybackService.stop(requireNotNull(call.argument<Int>("session")))
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (error: RuntimeException) {
                result.error("METRONOME_SOUND_ERROR", "无法启动后台节拍器。", null)
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            documentsChannelName
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "pickDocument" -> pickDocument(result)
                "pickImage" -> pickImage(result)
                "loadImage" -> {
                    val uri = call.argument<String>("uri")
                    loadImage(uri, result)
                }
                "openWithSystemViewer" -> {
                    val uri = call.argument<String>("uri")
                    val mimeType = call.argument<String>("mimeType") ?: "application/pdf"
                    openWithSystemViewer(uri, mimeType, result)
                }
                "getPdfViewerApps" -> {
                    getPdfViewerApps(result)
                }
                "getAppIcon" -> {
                    val packageName = call.argument<String>("packageName") ?: ""
                    getAppIcon(packageName, result)
                }
                "openWithSpecificApp" -> {
                    val uri = call.argument<String>("uri")
                    val mimeType = call.argument<String>("mimeType") ?: "application/pdf"
                    val packageName = call.argument<String>("packageName") ?: ""
                    openWithSpecificApp(uri, mimeType, packageName, result)
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            pitchTraceChannelName
        ).also { pitchTraceChannel = it }
        .setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> {
                    val minFrequency = call.argument<Double>("minFrequency") ?: 80.0
                    val maxFrequency = call.argument<Double>("maxFrequency") ?: 2200.0
                    val windowSize = call.argument<Int>("windowSize") ?: 2048
                    val overlapRatio = call.argument<Double>("overlapRatio") ?: 0.5
                    startPitchTrace(minFrequency, maxFrequency, windowSize, overlapRatio, result)
                }
                "stop" -> {
                    try {
                        val path = RecordingCaptureService.active?.finish()
                        result.success(mapOf("recordingPath" to path))
                    } catch (_: Exception) {
                        result.error("RECORDING_SAVE", "无法保存录音。请检查设备存储空间。", null)
                    }
                }
                "listRecordings" -> listRecordings(result)
                "importRecording" -> pickRecording(result)
                "deleteRecording" -> {
                    val path = call.argument<String>("path")
                    if (path.isNullOrBlank()) {
                        result.error("INVALID_PATH", "录音路径无效。", null)
                    } else {
                        deleteRecording(path, result)
                    }
                }
                "shareRecording", "saveRecordingAs" -> {
                    exportRecording(
                        call.argument<String>("path").orEmpty(),
                        call.argument<String>("name").orEmpty(),
                        share = call.method == "shareRecording",
                        result = result
                    )
                }
                "playRecording" -> {
                    val path = call.argument<String>("path")
                    if (path.isNullOrBlank()) {
                        result.error("INVALID_PATH", "录音路径无效。", null)
                    } else {
                        playRecording(path, result)
                    }
                }
                "playReportAudio" -> {
                    playReportAudio(
                        call.argument<String>("path").orEmpty(),
                        call.argument<List<List<Int>>>("ranges"),
                        call.argument<Boolean>("loop") == true,
                        call.argument<Int>("initialPositionMs") ?: 0,
                        call.argument<Boolean>("fadeEdges") != false,
                        result
                    )
                }
                "stopPlayback" -> {
                    stopPlayback()
                    result.success(null)
                }
                "pausePlayback" -> {
                    pausePlayback()
                    result.success(null)
                }
                "resumePlayback" -> {
                    resumePlayback()
                    result.success(null)
                }
                "seekPlayback" -> {
                    val positionMs = call.argument<Int>("positionMs") ?: 0
                    seekPlayback(positionMs)
                    result.success(null)
                }
                "playbackPosition" -> {
                    val position = playbackSeekPositionMs
                        ?: runCatching { mediaPlayer?.currentPosition }.getOrNull()
                    result.success(position)
                }
                "pauseRecording" -> {
                    RecordingCaptureService.active?.pause()
                    result.success(null)
                }
                "resumeRecording" -> {
                    try {
                        checkNotNull(RecordingCaptureService.active).resume()
                        result.success(null)
                    } catch (_: Exception) {
                        result.error("RECORDING_RESUME", "无法继续录音，请检查麦克风是否可用。", null)
                    }
                }
                else -> result.notImplemented()
            }
        }

        EventChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            pitchTraceEventChannelName
        ).setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                pitchTraceEventSink = events
            }

            override fun onCancel(arguments: Any?) {
                pitchTraceEventSink = null
            }
        })
    }

    private fun startPitchTrace(
        minFrequency: Double,
        maxFrequency: Double,
        windowSize: Int,
        overlapRatio: Double,
        result: MethodChannel.Result
    ) {
        if (hasMicrophonePermission()) {
            startPitchTraceWithResult(minFrequency, maxFrequency, windowSize, overlapRatio, result)
            return
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            if (pendingPitchTraceStartResult != null) {
                result.error("PERMISSION_PENDING", "正在等待麦克风权限。", null)
                return
            }

            pendingPitchTraceStartResult = result
            pendingPitchTraceMinFrequency = minFrequency
            pendingPitchTraceMaxFrequency = maxFrequency
            pendingPitchTraceWindowSize = windowSize
            pendingPitchTraceOverlapRatio = overlapRatio
            requestPermissions(
                arrayOf(Manifest.permission.RECORD_AUDIO),
                pitchTracePermissionRequestCode
            )
            return
        }

        result.error("MIC_PERMISSION_DENIED", "没有麦克风权限。", null)
    }

    private fun startPitchTraceWithResult(
        minFrequency: Double,
        maxFrequency: Double,
        windowSize: Int = 2048,
        overlapRatio: Double = 0.5,
        result: MethodChannel.Result
    ) {
        try {
            RecordingCaptureService.start(this, RecordingCaptureService.Request(
                minFrequency, maxFrequency, windowSize, overlapRatio,
                { reading -> pitchTraceEventSink?.success(reading) },
                { error ->
                    if (error == null) result.success(null)
                    else result.error("PITCH_TRACE_START_FAILED", error.message ?: "无法开始录音。", null)
                },
                { path -> pitchTraceChannel?.invokeMethod("onRecordingInterrupted", path) }
            ))
        } catch (error: RuntimeException) {
            result.error("PITCH_TRACE_START_FAILED", "无法开始后台录音。", null)
        }
    }

    private fun hasMicrophonePermission(): Boolean {
        return Build.VERSION.SDK_INT < Build.VERSION_CODES.M ||
            checkSelfPermission(Manifest.permission.RECORD_AUDIO) ==
            PackageManager.PERMISSION_GRANTED
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        if (requestCode == pitchTracePermissionRequestCode) {
            val result = pendingPitchTraceStartResult ?: return
            pendingPitchTraceStartResult = null

            if (grantResults.isNotEmpty() &&
                grantResults[0] == PackageManager.PERMISSION_GRANTED
            ) {
                startPitchTraceWithResult(
                    pendingPitchTraceMinFrequency,
                    pendingPitchTraceMaxFrequency,
                    pendingPitchTraceWindowSize,
                    pendingPitchTraceOverlapRatio,
                    result
                )
            } else {
                result.error("MIC_PERMISSION_DENIED", "请允许麦克风权限后再使用听音。", null)
            }
            return
        }

        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }

    private fun pickDocument(result: MethodChannel.Result) {
        if (pendingPickResult != null) {
            result.error("PICK_IN_PROGRESS", "已有文件选择正在进行。", null)
            return
        }

        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "*/*"
            putExtra(
                Intent.EXTRA_MIME_TYPES,
                arrayOf("application/pdf", "image/*")
            )
            putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            addFlags(Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
        }

        try {
            pendingPickResult = result
            startActivityForResult(intent, pickDocumentRequestCode)
        } catch (error: ActivityNotFoundException) {
            pendingPickResult = null
            result.error("NO_FILE_PICKER", "没有找到可选择资料的应用。", null)
        }
    }

    private fun pickImage(result: MethodChannel.Result) {
        if (pendingPickResult != null) {
            result.error("PICK_IN_PROGRESS", "已有文件选择正在进行。", null)
            return
        }

        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "image/*"
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            addFlags(Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
        }

        try {
            pendingPickResult = result
            startActivityForResult(intent, pickImageRequestCode)
        } catch (error: ActivityNotFoundException) {
            pendingPickResult = null
            result.error("NO_FILE_PICKER", "没有找到可选择图片的应用。", null)
        }
    }

    private fun loadImage(uriString: String?, result: MethodChannel.Result) {
        val uri = parseUri(uriString, result) ?: return

        try {
            val bytes = contentResolver.openInputStream(uri)?.use { stream ->
                stream.readBytes()
            }

            if (bytes == null) {
                result.error("IMAGE_READ_FAILED", "无法读取图片。", null)
                return
            }

            result.success(bytes)
        } catch (error: SecurityException) {
            result.error("OPEN_DENIED", "没有权限读取这个图片，请重新添加。", null)
        } catch (error: RuntimeException) {
            result.error("IMAGE_READ_FAILED", error.message, null)
        }
    }

    private fun parseUri(
        uriString: String?,
        result: MethodChannel.Result
    ): Uri? {
        if (uriString.isNullOrBlank()) {
            result.error("INVALID_URI", "资料地址无效。", null)
            return null
        }

        return Uri.parse(uriString)
    }

    private fun openWithSystemViewer(
        uriString: String?,
        mimeType: String,
        result: MethodChannel.Result
    ) {
        if (uriString.isNullOrBlank()) {
            result.error("INVALID_URI", "资料地址无效。", null)
            return
        }

        try {
            val uri = Uri.parse(uriString)
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, mimeType)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(Intent.createChooser(intent, "用其他应用打开"))
            result.success(null)
        } catch (error: ActivityNotFoundException) {
            result.error("NO_VIEWER", "没有找到可打开 PDF 的应用，请安装 PDF 阅读器。", null)
        } catch (error: SecurityException) {
            result.error("OPEN_DENIED", "没有权限打开这个资料，请重新添加。", null)
        }
    }

    private fun getPdfViewerApps(result: MethodChannel.Result) {
        try {
            val intent = Intent(Intent.ACTION_VIEW).apply {
                type = "application/pdf"
            }
            val resolveInfos = packageManager.queryIntentActivities(intent, 0)
            val apps = resolveInfos.map { info ->
                mapOf(
                    "packageName" to info.activityInfo.packageName,
                    "appName" to info.loadLabel(packageManager).toString()
                )
            }
            result.success(apps)
        } catch (error: Exception) {
            result.error("GET_APPS_FAILED", error.message ?: "获取应用列表失败。", null)
        }
    }

    private fun getAppIcon(packageName: String, result: MethodChannel.Result) {
        try {
            val appInfo = packageManager.getApplicationInfo(packageName, 0)
            val drawable = packageManager.getApplicationIcon(appInfo)
            val bitmap = android.graphics.Bitmap.createBitmap(
                drawable.intrinsicWidth.coerceAtLeast(1),
                drawable.intrinsicHeight.coerceAtLeast(1),
                android.graphics.Bitmap.Config.ARGB_8888
            )
            val canvas = android.graphics.Canvas(bitmap)
            drawable.setBounds(0, 0, canvas.width, canvas.height)
            drawable.draw(canvas)

            val stream = java.io.ByteArrayOutputStream()
            bitmap.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, stream)
            val bytes = stream.toByteArray()
            result.success(bytes)
        } catch (error: Exception) {
            result.error("GET_ICON_FAILED", error.message ?: "获取应用图标失败。", null)
        }
    }

    private fun openWithSpecificApp(
        uriString: String?,
        mimeType: String,
        packageName: String,
        result: MethodChannel.Result
    ) {
        if (uriString.isNullOrBlank()) {
            result.error("INVALID_URI", "资料地址无效。", null)
            return
        }

        try {
            val uri = Uri.parse(uriString)
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, mimeType)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                setPackage(packageName)
            }
            startActivity(intent)
            result.success(null)
        } catch (error: ActivityNotFoundException) {
            result.error("NO_VIEWER", "指定的应用无法打开 PDF。", null)
        } catch (error: SecurityException) {
            result.error("OPEN_DENIED", "没有权限打开这个资料，请重新添加。", null)
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(
        requestCode: Int,
        resultCode: Int,
        data: Intent?
    ) {
        if (requestCode == pickDocumentRequestCode || requestCode == pickImageRequestCode) {
            handlePickedDocument(resultCode, data)
            return
        }
        if (requestCode == saveRecordingRequestCode) {
            finishRecordingSave(resultCode, data?.data)
            return
        }

        if (requestCode == importRecordingRequestCode) {
            finishRecordingImport(resultCode, data?.data)
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }

    private fun handlePickedDocument(resultCode: Int, data: Intent?) {
        val result = pendingPickResult ?: return
        pendingPickResult = null

        if (resultCode != Activity.RESULT_OK) {
            result.success(null)
            return
        }

        val items = mutableListOf<Map<String, Any?>>()
        val takeFlags = (data?.flags ?: 0) and Intent.FLAG_GRANT_READ_URI_PERMISSION

        // 处理多选：通过 clipData 获取所有 URI
        val clipData = data?.clipData
        if (clipData != null && clipData.itemCount > 0) {
            for (i in 0 until clipData.itemCount) {
                val uri = clipData.getItemAt(i).uri
                addUriToItems(uri, takeFlags, items)
            }
        } else {
            // 单选（兼容不支持多选的文件管理器）
            val uri = data?.data
            if (uri != null) {
                addUriToItems(uri, takeFlags, items)
            }
        }

        if (items.isEmpty()) {
            result.success(null)
            return
        }

        result.success(items)
    }

    private fun addUriToItems(
        uri: Uri,
        takeFlags: Int,
        items: MutableList<Map<String, Any?>>
    ) {
        if (takeFlags != 0) {
            try {
                contentResolver.takePersistableUriPermission(uri, takeFlags)
            } catch (_: SecurityException) {
            }
        }
        items.add(
            mapOf(
                "uri" to uri.toString(),
                "name" to displayNameFor(uri),
                "mimeType" to (contentResolver.getType(uri) ?: "application/octet-stream"),
                "sizeBytes" to sizeFor(uri)
            )
        )
    }

    private fun displayNameFor(uri: Uri): String {
        contentResolver.query(uri, null, null, null, null)?.use { cursor ->
            val index = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
            if (index >= 0 && cursor.moveToFirst()) {
                val value = cursor.getString(index)
                if (!value.isNullOrBlank()) return value
            }
        }

        return uri.lastPathSegment ?: "未命名 PDF"
    }

    private fun sizeFor(uri: Uri): Long? {
        contentResolver.query(uri, null, null, null, null)?.use { cursor ->
            val index = cursor.getColumnIndex(OpenableColumns.SIZE)
            if (index >= 0 && cursor.moveToFirst() && !cursor.isNull(index)) {
                return cursor.getLong(index)
            }
        }

        return null
    }

    @Suppress("DEPRECATION")
    private fun pickRecording(result: MethodChannel.Result) {
        if (pendingRecordingImport != null) {
            result.error("IMPORT_PENDING", "已有录音正在导入。", null)
            return
        }
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "audio/*"
        }
        pendingRecordingImport = result
        try {
            startActivityForResult(intent, importRecordingRequestCode)
        } catch (_: ActivityNotFoundException) {
            pendingRecordingImport = null
            result.error("IMPORT_PICKER", "系统文件选择器不可用。", null)
        }
    }

    private fun finishRecordingImport(resultCode: Int, uri: Uri?) {
        val result = pendingRecordingImport ?: return
        if (resultCode != Activity.RESULT_OK || uri == null) {
            pendingRecordingImport = null
            result.success(null)
            return
        }
        Thread({
            val imported = runCatching {
                val name = displayNameFor(uri)
                val file = RecordingAudioImport.import(applicationContext, uri, File(filesDir, "recordings"))
                mapOf("path" to file.absolutePath, "title" to name.substringBeforeLast('.').ifBlank { name })
            }
            runOnUiThread {
                if (pendingRecordingImport === result) {
                    pendingRecordingImport = null
                    imported.fold(result::success) {
                        result.error("IMPORT_AUDIO", "无法导入此音频。请检查文件、音频格式和存储空间。", null)
                    }
                }
            }
        }, "FluteRecordingImport").start()
    }

    private fun listRecordings(result: MethodChannel.Result) {
        val dir = File(filesDir, "recordings")
        if (!dir.exists()) {
            result.success(emptyList<Map<String, Any>>())
            return
        }
        val files = dir.listFiles { f -> f.name.endsWith(".wav") } ?: emptyArray()
        val list = files.sortedByDescending { it.lastModified() }.map { file ->
            val durationSeconds = runCatching { RecordingReportWav.durationMs(file) / 1000 }.getOrDefault(0)
            mapOf(
                "path" to file.absolutePath,
                "name" to file.name,
                "sizeBytes" to file.length(),
                "lastModified" to file.lastModified(),
                "durationSeconds" to durationSeconds
            )
        }
        result.success(list)
    }

    private fun deleteRecording(path: String, result: MethodChannel.Result) {
        val file = File(path)
        if (file.exists() && file.delete()) {
            result.success(null)
        } else {
            result.error("DELETE_FAILED", "无法删除录音文件。", null)
        }
    }

    private fun playRecording(path: String, result: MethodChannel.Result) {
        try {
            stopPlaybackInternal()
            val file = File(path)
            val player = MediaPlayer().apply {
                setDataSource(path)
                prepare()
                setOnSeekCompleteListener { mp ->
                    if (mediaPlayer === mp) playbackSeekPositionMs = null
                }
                setOnCompletionListener { mp ->
                    mp.release()
                    if (mediaPlayer === mp) {
                        mediaPlayer = null
                        playbackSeekPositionMs = null
                        // 通知 Flutter 播放完成
                        pitchTraceChannel?.invokeMethod("onPlaybackComplete", null)
                    }
                }
            }
            mediaPlayer = player
            player.start()
            result.success(mapOf("name" to file.name, "durationMs" to player.duration))
        } catch (e: Exception) {
            stopPlaybackInternal()
            result.error("PLAYBACK_ERROR", e.message, null)
        }
    }

    private fun stopPlayback() {
        stopPlaybackInternal()
    }

    private fun exportRecording(path: String, suggestedName: String, share: Boolean, result: MethodChannel.Result) {
        if (!share && pendingRecordingSave != null) {
            result.error("RECORDING_EXPORT_BUSY", "请先完成当前的另存操作。", null)
            return
        }
        try {
            val file = File(path).canonicalFile
            require(file.parentFile == File(filesDir, "recordings").canonicalFile &&
                file.isFile && file.extension.equals("wav", ignoreCase = true))
            val stem = suggestedName.trim()
                .replace(Regex("[\\\\/:*?\"<>|\\p{Cntrl}]"), "_")
                .replace(Regex("(?i)\\.wav$"), "")
                .take(100).trim(' ', '.')
            val name = if (stem.isEmpty()) file.name else "$stem.wav"
            if (share) {
                val uri = FileProvider.getUriForFile(this, "$packageName.recordings", file, name)
                val intent = Intent(Intent.ACTION_SEND).apply {
                    type = "audio/wav"
                    putExtra(Intent.EXTRA_STREAM, uri)
                    clipData = ClipData.newRawUri(name, uri)
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                }
                startActivity(Intent.createChooser(intent, "分享录音"))
                result.success(null)
            } else {
                val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                    type = "audio/wav"
                    addCategory(Intent.CATEGORY_OPENABLE)
                    putExtra(Intent.EXTRA_TITLE, name)
                }
                pendingRecordingSave = file to result
                startActivityForResult(intent, saveRecordingRequestCode)
            }
        } catch (_: Exception) {
            if (!share) pendingRecordingSave = null
            result.error("RECORDING_EXPORT", if (share) "无法分享这份录音。" else "无法另存这份录音。", null)
        }
    }

    private fun finishRecordingSave(resultCode: Int, destination: Uri?) {
        val (file, result) = pendingRecordingSave ?: return
        pendingRecordingSave = null
        if (resultCode != Activity.RESULT_OK || destination == null) {
            result.success(false)
            return
        }
        val resolver = contentResolver
        Thread({
            val saved = runCatching {
                file.inputStream().use { source ->
                    requireNotNull(resolver.openOutputStream(destination, "wt")).use { target ->
                        source.copyTo(target)
                    }
                }
            }.isSuccess
            if (!saved) {
                // ACTION_CREATE_DOCUMENT returns a new document. Roll back a failed copy.
                runCatching { DocumentsContract.deleteDocument(resolver, destination) }
            }
            runOnUiThread {
                if (saved) result.success(true)
                else result.error("RECORDING_EXPORT", "无法将录音写入所选位置。", null)
            }
        }, "FluteRecordingSave").start()
    }

    private fun pausePlayback() {
        reportStartAfterSeek = false
        try {
            mediaPlayer?.pause()
        } catch (_: Exception) {}
    }

    private fun resumePlayback() {
        if (reportPlaybackActive && playbackSeekPositionMs != null) {
            reportStartAfterSeek = true
            return
        }
        try {
            mediaPlayer?.start()
        } catch (_: Exception) {}
    }

    private fun seekPlayback(positionMs: Int) {
        val player = mediaPlayer ?: return
        try {
            playbackSeekPositionMs = positionMs
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                player.seekTo(positionMs.toLong(), MediaPlayer.SEEK_CLOSEST)
            } else {
                player.seekTo(positionMs)
            }
        } catch (_: Exception) {
            playbackSeekPositionMs = null
        }
    }

    private fun stopPlaybackInternal() {
        playbackGeneration++
        reportPlaybackActive = false
        reportStartAfterSeek = false
        playbackSeekPositionMs = null
        mediaPlayer?.release()
        mediaPlayer = null
        reportPlaybackFile?.delete()
        reportPlaybackFile = null
    }

    private fun playReportAudio(
        path: String,
        ranges: List<List<Int>>?,
        loop: Boolean,
        initialPositionMs: Int,
        fadeEdges: Boolean,
        result: MethodChannel.Result
    ) {
        stopPlaybackInternal()
        reportPlaybackActive = true
        val generation = playbackGeneration
        Thread({
            var temporary: File? = null
            try {
                val source = File(path).canonicalFile
                require(source.parentFile == File(filesDir, "recordings").canonicalFile && source.isFile)
                if (ranges != null) {
                    temporary = File.createTempFile("report-playback-", ".wav", cacheDir)
                    val intervals = ranges.map {
                        require(it.size == 2)
                        RecordingReportWav.Range(it[0], it[1])
                    }
                    RecordingReportWav.writePlayback(source, temporary, intervals, fadeEdges = fadeEdges) {
                        playbackGeneration == generation
                    }
                }
                playbackHandler.post {
                    if (playbackGeneration != generation) {
                        temporary?.delete()
                        result.success(null)
                    } else {
                        reportPlaybackFile = temporary
                        startReportPlayer(temporary ?: source, loop, initialPositionMs, result)
                    }
                }
            } catch (_: Exception) {
                temporary?.delete()
                playbackHandler.post {
                    if (playbackGeneration == generation) {
                        stopPlaybackInternal()
                        result.error("REPORT_PLAYBACK", "无法回听这份录音。", null)
                    } else {
                        result.success(null)
                    }
                }
            }
        }, "FluteReportPlayback").start()
    }

    private fun startReportPlayer(
        file: File, loop: Boolean, initialPositionMs: Int, result: MethodChannel.Result
    ) {
        try {
            val player = MediaPlayer()
            mediaPlayer = player
            fun finish() {
                if (mediaPlayer !== player) return
                stopPlaybackInternal()
                pitchTraceChannel?.invokeMethod("onPlaybackComplete", null)
            }
            player.setDataSource(file.absolutePath)
            player.setOnErrorListener { _, _, _ -> finish(); true }
            player.setOnCompletionListener { finish() }
            player.setOnSeekCompleteListener {
                if (mediaPlayer === player) {
                    playbackSeekPositionMs = null
                    if (reportStartAfterSeek) {
                        reportStartAfterSeek = false
                        runCatching { player.start() }.onFailure { finish() }
                    }
                }
            }
            player.prepare()
            player.isLooping = loop
            if (initialPositionMs > 0) {
                reportStartAfterSeek = true
                seekPlayback(initialPositionMs.coerceIn(0, (player.duration - 1).coerceAtLeast(0)))
                if (playbackSeekPositionMs == null) {
                    reportStartAfterSeek = false
                    player.start()
                }
            } else {
                player.start()
            }
            result.success(null)
        } catch (_: Exception) {
            stopPlaybackInternal()
            result.error("REPORT_PLAYBACK", "无法回听这份录音。", null)
        }
    }

    private fun requestMetronomeNotification() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED
        ) return

        val preferences = getPreferences(Context.MODE_PRIVATE)
        val askedKey = "metronome_notification_permission_requested"
        if (preferences.getBoolean(askedKey, false)) return
        preferences.edit().putBoolean(askedKey, true).apply()
        requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), metronomeNotificationRequestCode)
    }

    override fun onPause() {
        practiceUiVisible = false
        referencePiano?.setForeground(false)
        if (reportPlaybackActive) {
            stopPlaybackInternal()
            pitchTraceChannel?.invokeMethod("onPlaybackComplete", null)
        }
        super.onPause()
    }

    override fun onResume() {
        super.onResume()
        practiceUiVisible = true
        MetronomePlaybackService.snapshot()?.let {
            metronomeChannel?.invokeMethod("onTick", it + ("pulse" to false))
        }
        referencePiano?.setForeground(true)
    }

    override fun onDestroy() {
        pendingRecordingImport?.success(null)
        pendingRecordingImport = null
        pendingRecordingSave?.second?.success(false)
        pendingRecordingSave = null
        referencePiano?.release()
        referencePiano = null
        stopPlaybackInternal()
        runCatching { RecordingCaptureService.active?.finish() }
        MetronomePlaybackService.stop()
        MetronomePlaybackService.onTick = null
        MetronomePlaybackService.onEnded = null
        super.onDestroy()
    }


}

class RecordingFileProvider : FileProvider()
