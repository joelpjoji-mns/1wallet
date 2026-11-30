package com.joelpjoji.one.wallet

import android.content.Context
import es.antonborri.home_widget.HomeWidgetPlugin
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec

object WalletWidgetPublisher {
    fun register(context: Context, engine: FlutterEngine) {
        val messenger = engine.dartExecutor.binaryMessenger
        MethodChannel(messenger, "onewallet.native_widgets", StandardMethodCodec.INSTANCE,
            messenger.makeBackgroundTaskQueue()).setMethodCallHandler { call, result ->
            if (call.method != "publish") {
                result.notImplemented()
            } else {
                val snapshot = call.arguments as? String
                if (snapshot == null) {
                    android.util.Log.w("1WalletWidgets", "Invalid publication payload")
                    result.error("invalid_widget_snapshot", "Expected a widget snapshot.", null)
                } else {
                    try {
                        persist(context, snapshot)
                        result.success(null)
                    } catch (error: IllegalStateException) {
                        android.util.Log.e("1WalletWidgets", "Widget persistence failed: ${error.javaClass.simpleName}")
                        result.error("widget_snapshot_write", "Widget snapshot could not be saved.", null)
                    }
                }
            }
        }
    }

    fun persist(context: Context, snapshot: String) {
        try {
            check(HomeWidgetPlugin.getData(context).edit()
                .putString("native_widgets_v2", snapshot).commit()) {
                "Widget snapshot could not be persisted"
            }
        } finally {
            WalletWidgets.refresh(context)
        }
    }
}
