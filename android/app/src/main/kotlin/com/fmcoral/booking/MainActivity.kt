package com.fmcoral.booking

import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    private val apkMime = "application/vnd.android.package-archive"

    // MIUI / 部分 OEM 的安装器需要显式授权才能读取 FileProvider 内容。
    private val installerPackages = listOf(
        "com.android.packageinstaller",
        "com.google.android.packageinstaller",
        "com.miui.packageinstaller"
    )

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // 应用内更新：跳转安装未知应用设置、调起系统安装器。
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.fmcoral.booking/installer"
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "openInstallSettings" -> {
                    result.success(openInstallSettings())
                }

                "installApk" -> {
                    val path = call.argument<String>("path")
                    if (path.isNullOrEmpty()) {
                        result.error("invalid_path", "安装包路径为空", null)
                        return@setMethodCallHandler
                    }
                    val file = File(path)
                    if (!file.exists()) {
                        result.error("missing_file", "安装包不存在，请重新下载", null)
                        return@setMethodCallHandler
                    }
                    try {
                        val uri = FileProvider.getUriForFile(
                            this,
                            "$packageName.fileProvider",
                            file
                        )
                        if (startInstall(uri)) {
                            result.success(true)
                        } else if (!canInstallPackages()) {
                            // 没有安装未知应用的授权，交给 Dart 侧引导去设置。
                            result.error("need_permission", "系统未允许 Book 安装应用", null)
                        } else {
                            result.error("no_installer", "没有可用的安装程序", null)
                        }
                    } catch (e: Exception) {
                        if (!canInstallPackages()) {
                            result.error("need_permission", "系统未允许 Book 安装应用", null)
                        } else {
                            result.error("install_failed", e.message ?: "调起安装失败", null)
                        }
                    }
                }

                else -> result.notImplemented()
            }
        }
    }

    private fun canInstallPackages(): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            packageManager.canRequestPackageInstalls()
        } else {
            true
        }
    }

    /// 依次尝试 VIEW 与已废弃的 INSTALL_PACKAGE，兼容老版本与 MIUI 安装器。
    private fun startInstall(uri: Uri): Boolean {
        for (pkg in installerPackages) {
            try {
                grantUriPermission(pkg, uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
            } catch (_: Exception) {
            }
        }

        val candidates = listOf(buildViewIntent(uri), buildLegacyIntent(uri))
        for (intent in candidates) {
            try {
                startActivity(intent)
                return true
            } catch (_: ActivityNotFoundException) {
            } catch (_: SecurityException) {
            } catch (_: Exception) {
            }
        }
        return false
    }

    private fun buildViewIntent(uri: Uri): Intent {
        return Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, apkMime)
            clipData = ClipData.newRawUri("apk", uri)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
    }

    @Suppress("DEPRECATION")
    private fun buildLegacyIntent(uri: Uri): Intent {
        return Intent(Intent.ACTION_INSTALL_PACKAGE).apply {
            data = uri
            clipData = ClipData.newRawUri("apk", uri)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            putExtra(Intent.EXTRA_NOT_UNKNOWN_SOURCE, true)
            putExtra(Intent.EXTRA_INSTALLER_PACKAGE_NAME, packageName)
        }
    }

    /// 打开「安装未知应用」授权页；MIUI 上标准入口可能不可用，逐级回退。
    private fun openInstallSettings(): Boolean {
        val candidates = mutableListOf<Intent>()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            candidates.add(
                Intent(
                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                    Uri.parse("package:$packageName")
                )
            )
        }
        candidates.add(
            Intent(
                Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                Uri.parse("package:$packageName")
            )
        )
        candidates.add(Intent(Settings.ACTION_SECURITY_SETTINGS))
        candidates.add(Intent(Settings.ACTION_SETTINGS))

        for (intent in candidates) {
            try {
                startActivity(intent)
                return true
            } catch (_: Exception) {
            }
        }
        return false
    }
}
