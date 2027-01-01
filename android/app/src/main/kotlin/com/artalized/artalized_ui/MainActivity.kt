// Copyright 2026 Dennis Logghe
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.

package com.artalized.artalized_ui

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

/** Serves lib/src/updates/android_updater.dart, which checks the APK first. */
class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        deleteInstalledPackage()
        // The channel answers an exception thrown here as an error.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "artalized/client_installer")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "canInstall" -> result.success(canInstall())
                    "openInstallSetting" -> {
                        openInstallSetting()
                        result.success(null)
                    }
                    "packageDirectory" -> {
                        packageDirectory().mkdirs()
                        result.success(packageDirectory().path)
                    }
                    "openInstaller" -> {
                        openInstaller(File(call.arguments as String))
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun packageDirectory() = File(filesDir, "updates")

    /** Removes the downloaded client once the app is newer than the download. */
    private fun deleteInstalledPackage() {
        val installedAt = packageManager.getPackageInfo(packageName, 0).lastUpdateTime
        packageDirectory().listFiles()?.filter { it.lastModified() < installedAt }?.forEach { it.delete() }
    }

    /** Before Android 8 one system-wide setting applies, and the installer asks for it itself. */
    private fun canInstall() =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.O || packageManager.canRequestPackageInstalls()

    private fun openInstallSetting() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName")))
        }
    }

    private fun openInstaller(apk: File) {
        val uri = FileProvider.getUriForFile(this, "$packageName.updates", apk)
        startActivity(
            Intent(Intent.ACTION_VIEW)
                .setDataAndType(uri, "application/vnd.android.package-archive")
                // A task of its own, because this app ends when it is replaced.
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK),
        )
    }
}
