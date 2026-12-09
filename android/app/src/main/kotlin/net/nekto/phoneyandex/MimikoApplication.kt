package net.nekto.phoneyandex

import android.app.Activity
import android.content.ComponentName
import android.content.Intent
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.StatFs
import android.provider.Settings
import android.util.Log
import android.view.WindowManager
import androidx.core.content.FileProvider
import com.ryanheise.audioservice.MimikoMediaButtons
import android.app.Application
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import net.nekto.mimiko_native.MimikoNativePlugin
import java.io.File
import java.util.concurrent.Executors

/**
 * Подключает нативный канал `net.nekto.mimiko/platform` для всех движков
 * приложения (UI, фоновый AudioService при запуске с гарнитуры и WorkManager)
 * и держит общий обработчик системных вызовов.
 */
class MimikoApplication : Application(), MimikoNativePlugin.HostBridge {
    @Volatile
    private var preferredHz = 120f

    @Volatile
    private var pendingSharedLink: String? = null

    private val uiHandler = android.os.Handler(android.os.Looper.getMainLooper())

    override fun onCreate() {
        super.onCreate()
        Log.i(LOG_TAG, "Application.onCreate")
        MimikoNativePlugin.hostBridge = this
    }

    override fun onEngineAttached() {
        Log.i(LOG_TAG, "Application.onEngineAttached")
        MimikoMediaButtons.install()
    }

    override fun onActivityIntent(
        intent: Intent?,
        isReattach: Boolean,
        channel: MethodChannel?,
    ) {
        if (isReattach || intent == null) return
        if ((intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) != 0) return
        val shared = sharedTextOf(intent) ?: return
        Log.i(LOG_TAG, "Application.onActivityIntent: shared=${shared.length}ch")
        pendingSharedLink = shared
        if (channel != null) {
            uiHandler.post {
                channel.invokeMethod(
                    "onSharedLink",
                    shared,
                    object : MethodChannel.Result {
                        override fun success(result: Any?) {
                            if (pendingSharedLink == shared) {
                                pendingSharedLink = null
                            }
                        }

                        override fun error(
                            errorCode: String,
                            errorMessage: String?,
                            errorDetails: Any?,
                        ) {
                            // Оставляем в pendingSharedLink до getInitialSharedLink().
                        }

                        override fun notImplemented() {
                            // На холодном старте Dart ещё не подписан: заберёт через getInitialSharedLink().
                        }
                    },
                )
            }
        }
    }

    override fun onMethodCall(
        call: MethodCall,
        result: MethodChannel.Result,
        activity: Activity?,
    ): Boolean {
        when (call.method) {
            "setFrameRate" -> {
                preferredHz = (call.arguments as? Number)?.toFloat() ?: 0f
                if (activity != null) {
                    applyFrameRate(activity, preferredHz)
                    result.success(actualRefreshRate(activity))
                } else {
                    result.success(0f)
                }
            }

            "shareText" -> {
                val text = call.arguments as? String
                if (text.isNullOrBlank()) {
                    result.error("bad_argument", "текст пустой", null)
                } else {
                    result.success(shareText(activity, text))
                }
            }

            "getInitialSharedLink" -> {
                val text = pendingSharedLink
                pendingSharedLink = null
                result.success(text)
            }

            "getMediaInfo" -> {
                val path = call.arguments as? String
                if (path.isNullOrBlank()) {
                    result.error("bad_argument", "path пустой", null)
                } else {
                    mediaExecutor.execute {
                        val info = mediaInfo(path)
                        uiHandler.post { result.success(info) }
                    }
                }
            }

            "setLauncherIcon" -> {
                val component = call.arguments as? String
                if (component.isNullOrBlank() || component !in ALIASES) {
                    result.error("bad_argument", "неизвестный component", null)
                } else {
                    runCatching { setLauncherIcon(component) }
                        .onSuccess { result.success(true) }
                        .onFailure { result.error("icon_failed", it.message, null) }
                }
            }

            "freeBytes" -> result.success(freeBytes())
            "appVersion" -> result.success(appVersion())
            "installApk" -> {
                val path = call.arguments as? String
                if (path.isNullOrBlank()) {
                    result.error("bad_argument", "path пустой", null)
                } else {
                    result.success(installApk(activity, path))
                }
            }

            "networkStatus" -> result.success(networkStatus())
            "patchMediaButtons" -> {
                MimikoMediaButtons.install()
                result.success(null)
            }

            else -> return false
        }
        return true
    }

    fun applyCurrentFrameRate(activity: Activity) {
        applyFrameRate(activity, preferredHz)
    }

    private fun sharedTextOf(intent: Intent): String? =
        if (intent.action == Intent.ACTION_SEND &&
            intent.type?.startsWith("text/") == true
        ) {
            intent.getStringExtra(Intent.EXTRA_TEXT)
        } else {
            null
        }

    private fun shareText(activity: Activity?, text: String): Boolean = runCatching {
        val send = Intent(Intent.ACTION_SEND).apply {
            type = "text/plain"
            putExtra(Intent.EXTRA_TEXT, text)
        }
        val chooser = Intent.createChooser(send, null)
        if (activity != null) {
            activity.startActivity(chooser)
        } else {
            chooser.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            startActivity(chooser)
        }
    }.isSuccess

    @Suppress("DEPRECATION")
    private fun displayOrNull(activity: Activity): android.view.Display? =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) activity.display
        else activity.windowManager.defaultDisplay

    @Suppress("DEPRECATION")
    private fun applyFrameRate(activity: Activity, hz: Float) {
        val window = activity.window ?: return
        val params = window.attributes
        val display = displayOrNull(activity) ?: return
        val current = display.supportedModes
        val activeMode = display.mode
        val sameResolution = current.filter {
            it.physicalWidth == activeMode.physicalWidth &&
                it.physicalHeight == activeMode.physicalHeight
        }.ifEmpty { current.toList() }
        val best = if (hz > 0f) {
            sameResolution.minByOrNull { kotlin.math.abs(it.refreshRate - hz) }
        } else {
            null
        }
        val wantedId = best?.modeId ?: 0
        var changed = false
        if (params.preferredDisplayModeId != wantedId) {
            params.preferredDisplayModeId = wantedId
            changed = true
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.VANILLA_ICE_CREAM) {
            val boost = hz <= 0f || hz >= 90f
            params.setFrameRateBoostOnTouchEnabled(boost)
            val view = window.decorView
            val target = if (hz > 0f) hz else 0f
            if (view.requestedFrameRate != target) {
                view.requestedFrameRate = target
            }
        }
        if (changed) window.attributes = params
    }

    private fun actualRefreshRate(activity: Activity): Float =
        runCatching { displayOrNull(activity)?.refreshRate ?: 0f }.getOrDefault(0f)

    private fun mediaInfo(path: String): Map<String, Any?> {
        val retriever = android.media.MediaMetadataRetriever()
        return try {
            retriever.setDataSource(path)
            val art = retriever.embeddedPicture
            mapOf(
                "title" to retriever.extractMetadata(
                    android.media.MediaMetadataRetriever.METADATA_KEY_TITLE,
                ),
                "artist" to retriever.extractMetadata(
                    android.media.MediaMetadataRetriever.METADATA_KEY_ARTIST,
                ),
                "album" to retriever.extractMetadata(
                    android.media.MediaMetadataRetriever.METADATA_KEY_ALBUM,
                ),
                "durationMs" to (retriever.extractMetadata(
                    android.media.MediaMetadataRetriever.METADATA_KEY_DURATION,
                )?.toLongOrNull() ?: 0L),
                "art" to art,
            )
        } catch (e: Exception) {
            mapOf("error" to (e.message ?: "retriever failed"))
        } finally {
            runCatching { retriever.release() }
        }
    }

    private fun freeBytes(): Long = runCatching {
        StatFs(Environment.getDataDirectory().absolutePath).availableBytes
    }.getOrDefault(0L)

    @Suppress("DEPRECATION")
    private fun networkStatus(): Map<String, Boolean> {
        val manager = getSystemService(ConnectivityManager::class.java)
            ?: return mapOf(
                "connected" to false,
                "wifi" to false,
                "unmetered" to false,
                "vpn" to false,
            )
        val active = manager.activeNetwork
        val activeCaps = active?.let { manager.getNetworkCapabilities(it) }
        val all = manager.allNetworks.mapNotNull {
            manager.getNetworkCapabilities(it)
        }
        val wifi = all.any {
            it.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) &&
                it.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
        }
        val unmetered =
            activeCaps?.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED) == true ||
                all.any {
                    it.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED) &&
                        it.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
                }
        val connected =
            activeCaps?.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) == true
        return mapOf(
            "connected" to connected,
            "wifi" to wifi,
            "unmetered" to unmetered,
            "vpn" to (activeCaps?.hasTransport(NetworkCapabilities.TRANSPORT_VPN) == true),
        )
    }

    /**
     * Сначала включаем новый launcher-alias, затем отключаем остальные:
     * иначе в момент переключения в системе не остаётся ни одного активного
     * LAUNCHER-компонента и лаунчер/система может снять процесс или ярлык.
     */
    private fun setLauncherIcon(component: String) {
        fun setAlias(alias: String, enabled: Boolean) {
            val name = ComponentName(packageName, "$packageName.$alias")
            val targetState = if (enabled) {
                PackageManager.COMPONENT_ENABLED_STATE_ENABLED
            } else {
                PackageManager.COMPONENT_ENABLED_STATE_DISABLED
            }
            if (packageManager.getComponentEnabledSetting(name) != targetState) {
                packageManager.setComponentEnabledSetting(
                    name,
                    targetState,
                    PackageManager.DONT_KILL_APP,
                )
            }
        }
        setAlias(component, enabled = true)
        for (alias in ALIASES) {
            if (alias != component) setAlias(alias, enabled = false)
        }
    }

    private fun appVersion(): String = runCatching {
        val info = if (Build.VERSION.SDK_INT >= 33) {
            packageManager.getPackageInfo(packageName, PackageManager.PackageInfoFlags.of(0))
        } else {
            @Suppress("DEPRECATION")
            packageManager.getPackageInfo(packageName, 0)
        }
        info.versionName ?: ""
    }.getOrDefault("")

    private fun installApk(activity: Activity?, path: String): Boolean {
        val updatesDir = runCatching { File(cacheDir, "updates").canonicalFile }.getOrNull()
            ?: return false
        val file = runCatching { File(path).canonicalFile }.getOrNull() ?: return false
        val allowedPrefix = updatesDir.path + File.separator
        if (!file.path.startsWith(allowedPrefix) ||
            !file.name.endsWith(".apk", ignoreCase = true)
        ) {
            return false
        }
        if (!file.exists() || !file.isFile || file.length() == 0L) return false
        if (Build.VERSION.SDK_INT >= 26 && !packageManager.canRequestPackageInstalls()) {
            runCatching {
                val permIntent = Intent(
                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                    Uri.parse("package:$packageName"),
                ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                (activity ?: this).startActivity(permIntent)
            }
            return false
        }
        return runCatching {
            val uri = FileProvider.getUriForFile(this, "$packageName.updates", file)
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, "application/vnd.android.package-archive")
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            (activity ?: this).startActivity(intent)
            true
        }.getOrDefault(false)
    }

    companion object {
        private const val LOG_TAG = "MimikoLog"
        private val mediaExecutor = Executors.newSingleThreadExecutor()
        private val ALIASES = listOf(
            "MimikoLauncherDefault",
            "MimikoLauncherAcid",
            "MimikoLauncherMono",
            "MimikoLauncherNight",
            "MimikoLauncherSunset",
            "MimikoLauncherMint",
            "MimikoLauncherViolet",
            "MimikoLauncherIce",
            "MimikoLauncherAmber",
            "MimikoLauncherForest",
        )
    }
}
