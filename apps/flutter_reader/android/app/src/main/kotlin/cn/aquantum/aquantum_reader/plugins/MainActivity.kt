// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 AQuantum Reader contributors.
package cn.aquantum.aquantum_reader.plugins

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import android.content.ComponentName
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Bundle

class MainActivity : FlutterActivity() {
    private lateinit var documents: AndroidDocuments
    private var recreated = false
    /** Flutter reads its settings (theme, deep links) from the component that
     * started it; the "Import to AQ" alias uses this activity's own. */
    override fun getMetaData(): Bundle? = packageManager
        .getActivityInfo(ComponentName(this, MainActivity::class.java), PackageManager.GET_META_DATA)
        .metaData
    override fun onCreate(savedInstanceState: Bundle?) {
        // Set before super: the engine, and so configureFlutterEngine, attaches inside it.
        recreated = savedInstanceState != null
        super.onCreate(savedInstanceState)
    }
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        documents = AndroidDocuments(this, flutterEngine.dartExecutor.binaryMessenger)
        flutterEngine.platformViewsController.registry.registerViewFactory(
            "cn.aquantum/document",
            DocumentWebViewFactory(flutterEngine.dartExecutor.binaryMessenger)
        )
        // A recreated activity or a relaunch from Recents replays the original
        // intent; that file was already handed over once.
        if (!recreated && (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) == 0) {
            documents.receive(intent)
        }
    }
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (::documents.isInitialized) documents.receive(intent)
    }
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (::documents.isInitialized && documents.onResult(requestCode, resultCode, data)) return
        super.onActivityResult(requestCode, resultCode, data)
    }
}
