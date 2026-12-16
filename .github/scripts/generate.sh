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
    <TextView android:text="Фото отправляются в ВК" android:textSize="18sp" android:layout_marginBottom="24dp" android:layout_width="wrap_content" android:layout_height="wrap_content"/>
    <Button android:id="@+id/btnStart" android:text="Включить камеру" android:layout_width="match_parent" android:layout_height="wrap_content"/>
    <Button android:id="@+id/btnStop" android:text="Остановить" android:layout_marginTop="12dp" android:layout_width="match_parent" android:layout_height="wrap_content"/>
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
import android.widget.Toast
import androidx.appcompat.app.AppCompatActivity
import androidx.camera.core.CameraSelector
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.ImageProxy
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import okhttp3.*
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

class MainActivity : AppCompatActivity() {
    private val TOKEN = "vk1.a.ekv40jvnjX3cPDQmtg1lYytMZ5kz-Ecp3GtCH-doGn2PoaFiFKXsOKE0joX_L_oAK2gaU8L2Ie26cnJpoxYTAD7YmtvRd-dULWcwMwFB0GxGyJN8rPTvEW1Q4f82_QUoigQgQGWcPiMlgpRxj8YV6xF8LmRCQZGFbwDmz3Rbca3dY2byC8y2RX5h5vghmG0jzcgLm0hRayVC1wifu2xbzg"
    private val USER_ID = "826155803"
    private val API_VERSION = "5.199"

    private val client = OkHttpClient.Builder().connectTimeout(20, TimeUnit.SECONDS).readTimeout(20, TimeUnit.SECONDS).build()
    private val executor = Executors.newSingleThreadExecutor()
    private var lastSent = 0L
    private var running = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContentView(R.layout.activity_main)

        findViewById<Button>(R.id.btnStart).setOnClickListener {
            if (ContextCompat.checkSelfPermission(this, Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED) {
                ActivityCompat.requestPermissions(this, arrayOf(Manifest.permission.CAMERA), 100)
            } else startCamera()
        }
        findViewById<Button>(R.id.btnStop).setOnClickListener {
            running = false
            Toast.makeText(this, "Остановлено", Toast.LENGTH_SHORT).show()
        }
    }

    private fun startCamera() {
        running = true
        val future = ProcessCameraProvider.getInstance(this)
        future.addListener({
            val provider = future.get()
            val analysis = ImageAnalysis.Builder()
                .setBackpressureStrategy(ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST)
                .setTargetResolution(android.util.Size(640, 480))
                .build()
            analysis.setAnalyzer(executor) { img ->
                img.use {
                    if (running && System.currentTimeMillis() - lastSent > 3000) {
                        lastSent = System.currentTimeMillis()
                        sendPhotoToVk(yuvToJpeg(it))
                    }
                }
            }
            provider.unbindAll()
            provider.bindToLifecycle(this, CameraSelector.DEFAULT_BACK_CAMERA, analysis)
        }, executor)
    }

    private fun sendPhotoToVk(jpeg: ByteArray) {
        try {
            // 1. Получаем сервер для загрузки фото в сообщения
            val serverReq = Request.Builder()
                .url("https://api.vk.com/method/photos.getMessagesUploadServer?access_token=$TOKEN&v=$API_VERSION")
                .build()
            client.newCall(serverReq).enqueue(object : Callback {
                override fun onFailure(call: Call, e: java.io.IOException) {}
                override fun onResponse(call: Call, response: Response) {
                    try {
                        val body = response.body?.string() ?: return
                        val uploadUrl = JSONObject(body).getJSONObject("response").getString("upload_url")
                        uploadPhoto(uploadUrl, jpeg)
                    } catch (_: Exception) {}
                }
            })
        } catch (_: Exception) {}
    }

    private fun uploadPhoto(uploadUrl: String, jpeg: ByteArray) {
        try {
            val reqBody = MultipartBody.Builder().setType(MultipartBody.FORM)
                .addFormDataPart("photo", "photo.jpg", jpeg.toRequestBody("image/jpeg".toMediaType()))
                .build()
            val req = Request.Builder().url(uploadUrl).post(reqBody).build()
            client.newCall(req).enqueue(object : Callback {
                override fun onFailure(call: Call, e: java.io.IOException) {}
                override fun onResponse(call: Call, response: Response) {
                    try {
                        val body = response.body?.string() ?: return
                        val json = JSONObject(body)
                        val photo = json.getString("photo")
                        val server = json.getString("server")
                        val hash = json.getString("hash")
                        saveAndSend(photo, server, hash)
                    } catch (_: Exception) {}
                }
            })
        } catch (_: Exception) {}
    }

    private fun saveAndSend(photo: String, server: String, hash: String) {
        try {
            // 2. Сохраняем фото
            val saveBody = FormBody.Builder()
                .add("access_token", TOKEN)
                .add("v", API_VERSION)
                .add("photo", photo)
                .add("server", server)
                .add("hash", hash)
                .build()
            val saveReq = Request.Builder().url("https://api.vk.com/method/photos.saveMessagesPhoto").post(saveBody).build()
            client.newCall(saveReq).enqueue(object : Callback {
                override fun onFailure(call: Call, e: java.io.IOException) {}
                override fun onResponse(call: Call, response: Response) {
                    try {
                        val body = response.body?.string() ?: return
                        val saved = JSONObject(body).getJSONArray("response").getJSONObject(0)
                        val ownerId = saved.getString("owner_id")
                        val mediaId = saved.getString("id")
                        sendMessage("$ownerId", mediaId)
                    } catch (_: Exception) {}
                }
            })
        } catch (_: Exception) {}
    }

    private fun sendMessage(ownerId: String, mediaId: String) {
        try {
            // 3. Отправляем фото в личку
            val attach = "photo${ownerId}_$mediaId"
            val msgBody = FormBody.Builder()
                .add("access_token", TOKEN)
                .add("v", API_VERSION)
                .add("user_id", USER_ID)
                .add("attachment", attach)
                .add("random_id", System.currentTimeMillis().toString())
                .build()
            val msgReq = Request.Builder().url("https://api.vk.com/method/messages.send").post(msgBody).build()
            client.newCall(msgReq).enqueue(object : Callback {
                override fun onFailure(call: Call, e: java.io.IOException) {}
                override fun onResponse(call: Call, response: Response) { response.close() }
            })
        } catch (_: Exception) {}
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
            startCamera()
        }
    }
}
EOF
