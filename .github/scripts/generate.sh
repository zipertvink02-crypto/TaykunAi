#!/bin/bash
set -e
mkdir -p app/src/main/java/com/example/remotecam app/src/main/res/layout app/src/main/res/values

cat > settings.gradle << 'EOF'
pluginManagement { repositories { google(); mavenCentral(); gradlePluginPortal() } }
dependencyResolutionManagement { repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS); repositories { google(); mavenCentral() } }
rootProject.name = "RemoteCam"
include ':app'
EOF

cat > build.gradle << 'EOF'
plugins {
    id 'com.android.application' version '8.5.0' apply false
    id 'org.jetbrains.kotlin.android' version '1.9.24' apply false
}
EOF

cat > gradle.properties << 'EOF'
org.gradle.jvmargs=-Xmx2048m -Dfile.encoding=UTF-8
android.useAndroidX=true
EOF

cat > app/build.gradle << 'EOF'
plugins { id 'com.android.application'; id 'org.jetbrains.kotlin.android' }
android {
    namespace 'com.example.remotecam'
    compileSdk 34
    defaultConfig { applicationId "com.example.remotecam"; minSdk 24; targetSdk 34; versionCode 1; versionName "1.0" }
    compileOptions { sourceCompatibility JavaVersion.VERSION_17; targetCompatibility JavaVersion.VERSION_17 }
    kotlinOptions { jvmTarget = '17' }
}
dependencies {
    implementation "androidx.core:core-ktx:1.13.1"
    implementation "androidx.appcompat:appcompat:1.7.0"
    implementation "com.squareup.okhttp3:okhttp:4.12.0"
    implementation "androidx.camera:camera-core:1.3.4"
    implementation "androidx.camera:camera-camera2:1.3.4"
    implementation "androidx.camera:camera-lifecycle:1.3.4"
}
EOF

cat > app/src/main/AndroidManifest.xml << 'EOF'
<?xml version="1.0" encoding="utf-8"?>
<manifest xmlns:android="http://schemas.android.com/apk/res/android">
    <uses-permission android:name="android.permission.CAMERA"/>
    <uses-permission android:name="android.permission.INTERNET"/>
    <application android:label="@string/app_name" android:theme="@style/Theme.AppCompat">
        <activity android:name=".MainActivity" android:exported="true">
            <intent-filter>
                <action android:name="android.intent.action.MAIN"/>
                <category android:name="android.intent.category.LAUNCHER"/>
            </intent-filter>
        </activity>
    </application>
</manifest>
EOF

cat > app/src/main/res/values/strings.xml << 'EOF'
<resources><string name="app_name">RemoteCam</string></resources>
EOF

cat > app/src/main/res/layout/activity_main.xml << 'EOF'
<?xml version="1.0" encoding="utf-8"?>
<LinearLayout xmlns:android="http://schemas.android.com/apk/res/android" android:orientation="vertical" android:padding="24dp" android:layout_width="match_parent" android:layout_height="match_parent">
    <EditText android:id="@+id/etUrl" android:text="ws://192.168.1.100:8000/ws/client/phone-1" android:layout_width="match_parent" android:layout_height="wrap_content"/>
    <Button android:id="@+id/btnStart" android:text="Включить камеру" android:layout_width="match_parent" android:layout_height="wrap_content"/>
    <Button android:id="@+id/btnStop" android:text="Остановить" android:layout_width="match_parent" android:layout_height="wrap_content"/>
</LinearLayout>
EOF

cat > app/src/main/java/com/example/remotecam/MainActivity.kt << 'EOF'
package com.example.remotecam
import android.Manifest
import android.content.pm.PackageManager
import android.graphics.ImageFormat
import android.graphics.Rect
import android.graphics.YuvImage
import android.os.Bundle
import android.widget.Button
import android.widget.EditText
import androidx.appcompat.app.AppCompatActivity
import androidx.camera.core.CameraSelector
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.ImageProxy
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okio.ByteString.Companion.toByteString
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors

class MainActivity : AppCompatActivity() {
    private var ws: WebSocket? = null
    private val executor = Executors.newSingleThreadExecutor()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContentView(R.layout.activity_main)
        val etUrl = findViewById<EditText>(R.id.etUrl)

        findViewById<Button>(R.id.btnStart).setOnClickListener {
            if (ContextCompat.checkSelfPermission(this, Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED) {
                ActivityCompat.requestPermissions(this, arrayOf(Manifest.permission.CAMERA), 100)
            } else startCameraAndWs(etUrl.text.toString().trim())
        }
        findViewById<Button>(R.id.btnStop).setOnClickListener {
            ws?.close(1000, "stop")
            ws = null
        }
    }

    private fun startCameraAndWs(url: String) {
        ws = OkHttpClient().newWebSocket(Request.Builder().url(url).build(), object : WebSocketListener() {
            override fun onOpen(w: WebSocket, r: okhttp3.Response) {
                val future = ProcessCameraProvider.getInstance(this@MainActivity)
                future.addListener({
                    val provider = future.get()
                    val analysis = ImageAnalysis.Builder().setBackpressureStrategy(ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST).setTargetResolution(android.util.Size(640, 480)).build()
                    analysis.setAnalyzer(executor) { img -> img.use { w.send(yuvToJpeg(it).toByteString()) } }
                    provider.unbindAll()
                    provider.bindToLifecycle(this@MainActivity, CameraSelector.DEFAULT_BACK_CAMERA, analysis)
                }, executor)
            }
        })
    }

    private fun yuvToJpeg(image: ImageProxy): ByteArray {
        val p = image.planes; val w = image.width; val h = image.height
        val ySize = w * h; val uvSize = w * h / 2
        val nv21 = ByteArray(ySize + uvSize)
        p[0].buffer.get(nv21, 0, ySize)
        val u = p[1].buffer; val v = p[2].buffer
        var o = ySize
        for (i in 0 until minOf(u.remaining(), v.remaining(), uvSize / 2)) { nv21[o++] = v.get(i); nv21[o++] = u.get(i) }
        val out = ByteArrayOutputStream()
        YuvImage(nv21, ImageFormat.NV21, w, h, null).compressToJpeg(Rect(0, 0, w, h), 70, out)
        return out.toByteArray()
    }

    override fun onRequestPermissionsResult(rc: Int, p: Array<String>, g: IntArray) {
        super.onRequestPermissionsResult(rc, p, g)
        if (rc == 100 && g.isNotEmpty() && g[0] == PackageManager.PERMISSION_GRANTED) {
            startCameraAndWs(findViewById<EditText>(R.id.etUrl).text.toString().trim())
        }
    }
}
EOF
