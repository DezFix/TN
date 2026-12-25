package app.tn.tn

import android.content.ContentUris
import android.content.ContentValues
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.provider.OpenableColumns
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

/// Shared content waiting for the Dart side (share-into-TN feature).
object PendingShare {
    @Volatile
    var ready = false

    @Volatile
    var data: MutableMap<String, String?>? = null

    @Synchronized
    fun take(): Map<String, String?>? {
        val d = data
        data = null
        return d
    }
}

/// Widget row text-tap: chatId + entryId waiting for the Dart side (прямо к сообщению, как в "Ближайшее будущее").
object PendingOpenChat {
    @Volatile
    var chatId: String? = null
    @Volatile
    var entryId: String? = null

    @Synchronized
    fun take(): Map<String, String?>? {
        val c = chatId
        val e = entryId
        if (c == null) return null
        chatId = null
        entryId = null
        return mapOf("chatId" to c, "entryId" to e)
    }

    @Synchronized
    fun takeLegacy(): String? {
        val v = chatId
        chatId = null
        entryId = null
        return v
    }
}

/** Request code of the Downloads permission (Android 9 and older). */
private const val STORAGE_REQUEST = 7301

object PendingShortcut {
    @Volatile
    var action: String? = null

    @Synchronized
    fun take(): String? {
        val v = action
        action = null
        return v
    }
}

// FlutterFragmentActivity (not FlutterActivity) — required by local_auth's
// biometric prompt on Android.
class MainActivity : FlutterFragmentActivity() {

    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        // Edge-to-edge on Android 15: draw behind system bars, Flutter handles insets via WindowInsets.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            window.setDecorFitsSystemWindows(false)
        } else {
            @Suppress("DEPRECATION")
            window.decorView.systemUiVisibility = android.view.View.SYSTEM_UI_FLAG_LAYOUT_STABLE or android.view.View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN
        }
        super.onCreate(savedInstanceState)
        publishShortcuts()
    }

    /** Renders an emoji into a bitmap for shortcut icons — the two long-press
     * actions must be instantly distinguishable (memo vs calendar). */
    private fun emojiIcon(emoji: String): android.graphics.drawable.Icon {
        val density = resources.displayMetrics.density
        val size = (48 * density).toInt().coerceAtLeast(48)
        val bmp = android.graphics.Bitmap.createBitmap(size, size, android.graphics.Bitmap.Config.ARGB_8888)
        val canvas = android.graphics.Canvas(bmp)
        val paint = android.graphics.Paint(android.graphics.Paint.ANTI_ALIAS_FLAG).apply {
            textSize = size * 0.72f
            textAlign = android.graphics.Paint.Align.CENTER
        }
        val fm = paint.fontMetrics
        canvas.drawText(emoji, size / 2f, size / 2f - (fm.ascent + fm.descent) / 2f, paint)
        return android.graphics.drawable.Icon.createWithBitmap(bmp)
    }

    private fun publishShortcuts() {
        try {
            if (Build.VERSION.SDK_INT < 25) return
            val sm = getSystemService(android.content.pm.ShortcutManager::class.java) ?: return
            if (sm.isRequestPinShortcutSupported) {
                // Static shortcuts already declared in XML, but ensure dynamic for launchers that need it.
                // NOTE: each shortcut gets its OWN emoji icon (memo = quick note, calendar = agenda) —
                // sharing ic_launcher for both made them indistinguishable in the long-press menu.
                val quick = android.content.pm.ShortcutInfo.Builder(this, "quick_note")
                    .setShortLabel(getString(R.string.shortcut_quick_note))
                    .setLongLabel(getString(R.string.shortcut_quick_note_long))
                    .setIcon(emojiIcon("\uD83D\uDCDD")) // 📝 memo
                    .setIntent(Intent("app.tn.tn.SHORTCUT_QUICK_NOTE").setPackage(packageName).setClassName(packageName, "app.tn.tn.MainActivity"))
                    .build()
                val agenda = android.content.pm.ShortcutInfo.Builder(this, "agenda")
                    .setShortLabel(getString(R.string.shortcut_agenda))
                    .setLongLabel(getString(R.string.shortcut_agenda_long))
                    .setIcon(emojiIcon("\uD83D\uDCC5")) // 📅 calendar
                    .setIntent(Intent("app.tn.tn.SHORTCUT_AGENDA").setPackage(packageName).setClassName(packageName, "app.tn.tn.MainActivity"))
                    .build()
                sm.dynamicShortcuts = listOf(quick, agenda)
            }
        } catch (_: Exception) {}
    }

    override fun getInitialRoute(): String {
        if (intent?.getBooleanExtra("open_settings", false) == true) return "/widget-settings"
        return super.getInitialRoute() ?: "/"
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (intent.getBooleanExtra("open_settings", false)) {
            flutterEngine?.let { engine ->
                MethodChannel(engine.dartExecutor.binaryMessenger, "tn/widget")
                    .invokeMethod("openSettings", null)
            }
        }
        when (intent.action) {
            "app.tn.tn.SHORTCUT_QUICK_NOTE" -> {
                flutterEngine?.let { engine ->
                    MethodChannel(engine.dartExecutor.binaryMessenger, "tn/widget")
                        .invokeMethod("shortcutQuickNote", null)
                } ?: run { PendingShortcut.action = "quick_note" }
            }
            "app.tn.tn.SHORTCUT_AGENDA" -> {
                flutterEngine?.let { engine ->
                    MethodChannel(engine.dartExecutor.binaryMessenger, "tn/widget")
                        .invokeMethod("shortcutAgenda", null)
                } ?: run { PendingShortcut.action = "agenda" }
            }
        }
        val chatId = intent.getStringExtra("open_chat")
        val entryId = intent.getStringExtra("open_entry")
        if (!chatId.isNullOrEmpty()) {
            flutterEngine?.let { engine ->
                val args: Any = if (!entryId.isNullOrEmpty()) mapOf("chatId" to chatId, "entryId" to entryId) else chatId
                MethodChannel(engine.dartExecutor.binaryMessenger, "tn/widget")
                    .invokeMethod("openChat", args)
            } ?: run {
                PendingOpenChat.chatId = chatId
                PendingOpenChat.entryId = entryId
            }
        }
        handleShareIntent(intent)?.let { share ->
            if (PendingShare.ready) {
                flutterEngine?.let { engine ->
                    MethodChannel(engine.dartExecutor.binaryMessenger, "tn/share")
                        .invokeMethod("onShare", share)
                }
            } else {
                PendingShare.data = share.toMutableMap()
            }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "tn/audio")
            .setMethodCallHandler { call, result ->
                val source = call.argument<String>("source")
                val target = call.argument<String>("target")
                if (call.method != "toWav" || source == null || target == null) {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                Thread {
                    val error = runCatching { TnAudio.toWav(source, target) }.exceptionOrNull()
                    runOnUiThread {
                        if (error == null) result.success(null)
                        else result.error("decode", error.toString(), null)
                    }
                }.start()
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "tn/widget")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "update" -> {
                        TnDayWidgetProvider.updateAll(applicationContext)
                        TnKanbanWidgetProvider.updateAll(applicationContext)
                        result.success(null)
                    }
                    "getPendingOpenChat" -> {
                        result.success(PendingOpenChat.take())
                    }
                    "getPendingShortcut" -> {
                        result.success(PendingShortcut.take())
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "tn/share")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "setReady" -> {
                        PendingShare.ready = true
                        result.success(null)
                    }
                    "getPending" -> result.success(PendingShare.take())
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "tn/install")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "installApk" -> {
                        val path = call.arguments as? String
                        if (path != null) {
                            try {
                                val file = File(path)
                                if (!file.exists() || file.length() < 8L) {
                                    result.error("INSTALL_FAILED", "update file missing or too small", null)
                                    return@setMethodCallHandler
                                }
                                val uri: Uri = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                                    FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
                                } else {
                                    Uri.fromFile(file)
                                }
                                // ACTION_INSTALL_PACKAGE is the dedicated
                                // installer action; some OEM shells misreport
                                // plain ACTION_VIEW installs as "package
                                // corrupted". ClipData carries the explicit
                                // read grant — several Android 14 skins need
                                // it on top of FLAG_GRANT_READ_URI_PERMISSION.
                                val action = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N)
                                    Intent.ACTION_INSTALL_PACKAGE else Intent.ACTION_VIEW
                                val intent = Intent(action).apply {
                                    setDataAndType(uri, "application/vnd.android.package-archive")
                                    clipData = android.content.ClipData.newRawUri("TN_UPDATE", uri)
                                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                                        putExtra(Intent.EXTRA_RETURN_RESULT, false)
                                    }
                                }
                                startActivity(intent)
                                result.success(true)
                            } catch (e: Exception) {
                                result.error("INSTALL_FAILED", e.message, null)
                            }
                        } else {
                            result.error("NO_PATH", "No file path provided", null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "tn/appInfo")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getAbi" -> result.success(Build.SUPPORTED_ABIS.firstOrNull() ?: "arm64-v8a")
                    "getSupportedAbis" -> result.success(Build.SUPPORTED_ABIS.toList())
                    "getVersionCode" -> {
                        try {
                            val pInfo = packageManager.getPackageInfo(packageName, 0)
                            val vc = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) pInfo.longVersionCode else pInfo.versionCode.toLong()
                            result.success(vc)
                        } catch (_: Exception) { result.success(0L) }
                    }
                    "isUniversal" -> {
                        // Universal APK contains multiple ABIs, split contains single. We approximate via versionCode: universal <2000, splits >=2000
                        try {
                            val pInfo = packageManager.getPackageInfo(packageName, 0)
                            val vc = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) pInfo.longVersionCode else pInfo.versionCode.toLong()
                            // base = vc % 1000, universal if vc <1000 or vc==base, split if vc>=2000
                            val isUniversal = vc < 1000 || vc == vc % 1000L
                            // More reliable: check nativeLibraryDir contains multiple ABIs? Fallback to versionCode heuristic.
                            result.success(isUniversal)
                        } catch (_: Exception) { result.success(true) }
                    }
                    else -> result.notImplemented()
                }
            }
        // Local backups: scoped storage forbids direct writes to
        // /storage/emulated/0/Download on Android 10+, so files go through
        // MediaStore instead (no permission needed).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "tn/backup")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "saveToDownloads" -> {
                        val name = call.argument<String>("name")
                        val path = call.argument<String>("path")
                        val keepMax = call.argument<Int>("keepMax") ?: 3
                        if (name == null || path == null) {
                            result.error("BAD_ARGS", "name and path are required", null)
                            return@setMethodCallHandler
                        }
                        withStoragePermission { allowed ->
                            if (!allowed) {
                                result.error("NO_PERMISSION", "storage permission denied", null)
                            } else {
                                saveInBackground(result) {
                                    val saved = File(path).inputStream().use {
                                        writeToDownloads(name, "application/zip", it)
                                    }
                                    pruneDownloads(keepMax)
                                    saved
                                }
                            }
                        }
                    }
                    // Any attachment, streamed from app storage (no size limit).
                    "copyToDownloads" -> {
                        val name = call.argument<String>("name")
                        val path = call.argument<String>("path")
                        if (name == null || path == null) {
                            result.error("BAD_ARGS", "name and path are required", null)
                            return@setMethodCallHandler
                        }
                        withStoragePermission { allowed ->
                            if (!allowed) {
                                // The Dart side falls back to the app folder.
                                result.success(null)
                            } else {
                                saveInBackground(result) {
                                    File(path).inputStream().use {
                                        writeToDownloads(name, mimeOf(name), it)
                                    }
                                }
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        // App lock: FLAG_SECURE while the unlock UI is on screen, so screen
        // recording and the recents thumbnail cannot capture PIN-pad taps.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "tn/secure")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "on" -> {
                        window.addFlags(android.view.WindowManager.LayoutParams.FLAG_SECURE)
                        result.success(null)
                    }
                    "off" -> {
                        window.clearFlags(android.view.WindowManager.LayoutParams.FLAG_SECURE)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        // Cold start via a share action.
        intent?.let { handleShareIntent(it) }?.let { PendingShare.data = it.toMutableMap() }
        // Cold start via widget text tap (прямо к сообщению, как в "Ближайшее будущее").
        val openChatId = intent?.getStringExtra("open_chat")
        val openEntryId = intent?.getStringExtra("open_entry")
        if (!openChatId.isNullOrEmpty()) {
            PendingOpenChat.chatId = openChatId
            PendingOpenChat.entryId = openEntryId
        }
        when (intent?.action) {
            "app.tn.tn.SHORTCUT_QUICK_NOTE" -> PendingShortcut.action = "quick_note"
            "app.tn.tn.SHORTCUT_AGENDA" -> PendingShortcut.action = "agenda"
        }
    }

    /** Extracts shared text/media into a map, copying streams to app storage. */
    private fun handleShareIntent(intent: Intent): Map<String, String?>? {
        if (intent.action != Intent.ACTION_SEND) return null
        val mime = intent.type ?: return null
        val text = intent.getStringExtra(Intent.EXTRA_TEXT)
        @Suppress("DEPRECATION")
        val stream = intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)
        if (stream != null) {
            val name = queryName(stream)
            val copied = copyToAppStorage(stream, name) ?: return null
            return mapOf(
                "text" to (text ?: intent.extras?.getString(Intent.EXTRA_SUBJECT)),
                "path" to copied.absolutePath,
                "name" to (name ?: copied.name),
                "mime" to mime,
            )
        }
        if (!text.isNullOrBlank()) {
            return mapOf("text" to text, "path" to null as String?, "name" to null as String?, "mime" to mime)
        }
        return null
    }

    private fun queryName(uri: Uri): String? {
        return try {
            contentResolver.query(uri, null, null, null, null)?.use { c ->
                val idx = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (idx >= 0 && c.moveToFirst()) c.getString(idx) else null
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun copyToAppStorage(uri: Uri, originalName: String?): File? {
        return try {
            val dir = File(filesDir, "media").apply { mkdirs() }
            val safeName = (originalName ?: "shared-${System.currentTimeMillis()}")
                .replace(Regex("[^A-Za-z0-9._()-]"), "_")
                .takeLast(80)
            val dst = File(dir, "${System.currentTimeMillis()}-$safeName")
            contentResolver.openInputStream(uri)?.use { input ->
                dst.outputStream().use { input.copyTo(it) }
            } ?: return null
            dst
        } catch (_: Exception) {
            null
        }
    }

    /** Writes a backup zip into the public Downloads collection.
     *  shortcut: Android 10+ only (MediaStore Downloads); add a
     *  WRITE_EXTERNAL_STORAGE runtime request if Android 9 support is needed. */
    private var storageCallback: ((Boolean) -> Unit)? = null

    /** Android 9 and older need a permission to write into public Downloads. */
    private fun withStoragePermission(then: (Boolean) -> Unit) {
        val perm = android.Manifest.permission.WRITE_EXTERNAL_STORAGE
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q ||
            androidx.core.content.ContextCompat.checkSelfPermission(this, perm) ==
            android.content.pm.PackageManager.PERMISSION_GRANTED
        ) {
            then(true)
            return
        }
        if (storageCallback != null) {
            then(false)
            return
        }
        storageCallback = then
        androidx.core.app.ActivityCompat.requestPermissions(this, arrayOf(perm), STORAGE_REQUEST)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != STORAGE_REQUEST) return
        val cb = storageCallback
        storageCallback = null
        cb?.invoke(
            grantResults.firstOrNull() == android.content.pm.PackageManager.PERMISSION_GRANTED,
        )
    }

    private fun saveInBackground(result: MethodChannel.Result, save: () -> String) {
        Thread {
            try {
                val saved = save()
                runOnUiThread { result.success(saved) }
            } catch (e: Exception) {
                runOnUiThread {
                    result.error("SAVE_FAILED", e.message ?: "save failed", null)
                }
            }
        }.start()
    }

    @Suppress("DEPRECATION")
    private fun publicDownloads(): File =
        Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS)

    /** Before Android 10 there is no Downloads collection: write the file itself. */
    private fun writeLegacy(name: String, mime: String, input: java.io.InputStream): String {
        val dir = publicDownloads().apply { mkdirs() }
        val ext = name.substringAfterLast('.', "").let { if (it.isEmpty()) "" else ".$it" }
        val stem = name.removeSuffix(ext)
        var file = File(dir, name)
        var n = 1
        while (file.exists()) file = File(dir, "$stem (${n++})$ext")
        try {
            file.outputStream().use { input.copyTo(it) }
        } catch (e: Exception) {
            file.delete()
            throw e
        }
        android.media.MediaScannerConnection.scanFile(
            this, arrayOf(file.absolutePath), arrayOf(mime), null,
        )
        return "Download/${file.name}"
    }

    private fun mimeOf(name: String): String =
        android.webkit.MimeTypeMap.getSingleton()
            .getMimeTypeFromExtension(name.substringAfterLast('.', "").lowercase())
            ?: "application/octet-stream"

    private fun writeToDownloads(name: String, mime: String, input: java.io.InputStream): String {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return writeLegacy(name, mime, input)
        val resolver = contentResolver
        val collection = MediaStore.Downloads.EXTERNAL_CONTENT_URI
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, name)
            put(MediaStore.MediaColumns.MIME_TYPE, mime)
            put(MediaStore.MediaColumns.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS)
            put(MediaStore.MediaColumns.IS_PENDING, 1)
        }
        val uri = resolver.insert(collection, values)
            ?: throw java.io.IOException("MediaStore insert failed")
        try {
            resolver.openOutputStream(uri)?.use { input.copyTo(it) }
                ?: throw java.io.IOException("no output stream for $uri")
        } catch (e: Exception) {
            resolver.delete(uri, null, null)
            throw e
        }
        values.clear()
        values.put(MediaStore.MediaColumns.IS_PENDING, 0)
        resolver.update(uri, values, null, null)
        return "Download/$name"
    }

    /** Keeps at most [keepMax] tn-backup zips in Downloads, newest first. */
    private fun pruneDownloads(keepMax: Int) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            publicDownloads()
                .listFiles { f -> f.name.startsWith("tn-backup-") && f.name.endsWith(".zip") }
                ?.sortedByDescending { it.lastModified() }
                ?.drop(keepMax)
                ?.forEach { it.delete() }
            return
        }
        try {
            val collection = MediaStore.Downloads.EXTERNAL_CONTENT_URI
            val selection = MediaStore.MediaColumns.RELATIVE_PATH + " = ? AND " +
                MediaStore.MediaColumns.DISPLAY_NAME + " LIKE ?"
            val args = arrayOf(Environment.DIRECTORY_DOWNLOADS + "/", "tn-backup-%")
            val ids = mutableListOf<Long>()
            contentResolver.query(
                collection,
                arrayOf(MediaStore.MediaColumns._ID),
                selection,
                args,
                MediaStore.MediaColumns.DATE_ADDED + " DESC, " + MediaStore.MediaColumns._ID + " DESC",
            )?.use { c -> while (c.moveToNext()) ids.add(c.getLong(0)) }
            for (i in keepMax until ids.size) {
                try {
                    contentResolver.delete(
                        ContentUris.withAppendedId(collection, ids[i]), null, null,
                    )
                } catch (_: Exception) {}
            }
        } catch (_: Exception) {}
    }
}
