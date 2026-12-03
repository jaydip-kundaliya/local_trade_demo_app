package com.trade.app.local_trade_demo_app

import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterFragmentActivity() {
    private var lightTradeStreamer: LightTradeStreamer? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        lightTradeStreamer = LightTradeStreamer(flutterEngine.dartExecutor.binaryMessenger)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        lightTradeStreamer?.dispose()
        lightTradeStreamer = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
