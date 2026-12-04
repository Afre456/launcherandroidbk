#!/bin/bash
set -e
mkdir -p app/src/main/java/com/meu/launcher app/src/main/assets/css app/src/main/assets/js app/src/main/res/values app/src/main/res/drawable app/src/main/res/mipmap-anydpi-v26 app/src/main/res/mipmap-anydpi
cat > settings.gradle.kts <<'EOF_FILE'
pluginManagement { repositories { google(); mavenCentral(); gradlePluginPortal() } }
dependencyResolutionManagement { repositories { google(); mavenCentral() } }
rootProject.name = "Launcher"
include(":app")
EOF_FILE
cat > build.gradle.kts <<'EOF_FILE'
plugins {
    id("com.android.application") version "8.5.2" apply false
    id("org.jetbrains.kotlin.android") version "1.9.24" apply false
}
EOF_FILE
cat > app/build.gradle.kts <<'EOF_FILE'
plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}
android {
    namespace = "com.meu.launcher"
    compileSdk = 34
    defaultConfig {
        applicationId = "app.vortex.launcher"
        minSdk = 24
        targetSdk = 34
        versionCode = 16
        versionName = "alpha0.0.16"
    }
    signingConfigs {
        create("vortex") {
            storeFile = file("vortex.p12")
            storeType = "pkcs12"
            storePassword = "vortexkey2026"
            keyAlias = "vortex"
            keyPassword = "vortexkey2026"
        }
    }
    buildTypes {
        getByName("debug") {
            signingConfig = signingConfigs.getByName("vortex")
        }
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions { jvmTarget = "17" }
}
EOF_FILE
cat > app/src/main/AndroidManifest.xml <<'EOF_FILE'
<?xml version="1.0" encoding="utf-8"?>
<manifest xmlns:android="http://schemas.android.com/apk/res/android">
    <uses-permission android:name="android.permission.INTERNET"/>
    <uses-permission android:name="android.permission.QUERY_ALL_PACKAGES"/>
    <application android:label="VORTEX" android:icon="@mipmap/ic_launcher" android:roundIcon="@mipmap/ic_launcher" android:theme="@android:style/Theme.Black.NoTitleBar.Fullscreen">
        <activity android:name=".MainActivity" android:exported="true"
            android:configChanges="orientation|screenSize|keyboardHidden"
            android:launchMode="singleTask">
            <intent-filter>
                <action android:name="android.intent.action.MAIN"/>
                <category android:name="android.intent.category.LAUNCHER"/>
            </intent-filter>
            <intent-filter>
                <action android:name="android.intent.action.MAIN"/>
                <category android:name="android.intent.category.HOME"/>
                <category android:name="android.intent.category.DEFAULT"/>
            </intent-filter>
        </activity>
    </application>
</manifest>
EOF_FILE
cat > app/src/main/java/com/meu/launcher/MainActivity.kt <<'EOF_FILE'
package com.meu.launcher

import android.app.Activity
import android.app.AlertDialog
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Rect
import android.graphics.drawable.Drawable
import android.net.Uri
import android.os.Build
import android.provider.DocumentsContract
import android.view.View
import android.view.WindowManager
import android.os.Bundle
import android.util.Base64
import android.webkit.JsResult
import android.webkit.JavascriptInterface
import android.webkit.ValueCallback
import android.webkit.WebChromeClient
import android.webkit.WebView
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import kotlin.concurrent.thread

class MainActivity : Activity() {
    lateinit var web: WebView
    var chooser: ValueCallback<Array<Uri>>? = null

    override fun onCreate(b: Bundle?) {
        super.onCreate(b)
        if (Build.VERSION.SDK_INT >= 28) {
            val lp = window.attributes
            lp.layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
            window.attributes = lp
        }
        hideBars()
        web = WebView(this)
        setContentView(web)
        web.settings.javaScriptEnabled = true
        web.settings.domStorageEnabled = true
        web.settings.allowFileAccess = true
        web.addJavascriptInterface(Bridge(), "Native")
        web.webChromeClient = object : WebChromeClient() {
            override fun onJsConfirm(v: WebView, u: String, m: String, r: JsResult): Boolean {
                AlertDialog.Builder(this@MainActivity).setMessage(m)
                    .setPositiveButton("OK") { _, _ -> r.confirm() }
                    .setNegativeButton("Cancelar") { _, _ -> r.cancel() }
                    .setOnCancelListener { r.cancel() }.show()
                return true
            }
            override fun onShowFileChooser(w: WebView, cb: ValueCallback<Array<Uri>>, p: FileChooserParams): Boolean {
                chooser?.onReceiveValue(null)
                chooser = cb
                startActivityForResult(p.createIntent(), 1)
                return true
            }
        }
        web.loadUrl("file:///android_asset/index.html")
        if (Build.VERSION.SDK_INT >= 29) {
            web.addOnLayoutChangeListener { v, _, _, _, _, _, _, _, _ ->
                val d = resources.displayMetrics.density
                val h = (200 * d).toInt()
                val top = (v.height - h) / 2
                if (v.height > h) v.systemGestureExclusionRects = listOf(Rect(0, top, (36 * d).toInt(), top + h))
            }
        }
    }

    @Suppress("DEPRECATION")
    override fun onBackPressed() {
        web.evaluateJavascript("(window.onBack?window.onBack():false)") { r ->
            if (r != "true") super@MainActivity.onBackPressed()
        }
    }

    var pendingSave: String? = null
    var pendingTag = ""

    val db by lazy { Db(this) }

    val prefs by lazy { getSharedPreferences("l", MODE_PRIVATE) }

    fun dirName(tag: String): String {
        val t = prefs.getString("dir_" + tag, null) ?: return ""
        return try {
            val n = DocumentsContract.getTreeDocumentId(Uri.parse(t)).substringAfterLast('/').substringAfterLast(':')
            if (n.isEmpty()) tag else n
        } catch (e: Exception) {
            tag
        }
    }

    fun hideBars() {
        window.decorView.systemUiVisibility = View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY or View.SYSTEM_UI_FLAG_HIDE_NAVIGATION or
            View.SYSTEM_UI_FLAG_FULLSCREEN or View.SYSTEM_UI_FLAG_LAYOUT_STABLE or
            View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION or View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN
    }

    override fun onWindowFocusChanged(f: Boolean) {
        super.onWindowFocusChanged(f)
        if (f) hideBars()
    }

    fun idToPath(auth: String?, id: String): String {
        if (auth == "com.android.externalstorage.documents") {
            val p = id.split(":", limit = 2)
            if (p.size == 2) return if (p[0] == "primary") "/storage/emulated/0/" + p[1] else "/storage/" + p[0] + "/" + p[1]
        }
        return ""
    }

    fun runJs(s: String) {
        runOnUiThread { web.evaluateJavascript(s, null) }
    }

    fun post(u: String, h: HashMap<String, String>, body: String): String {
        val c = URL(u).openConnection() as HttpURLConnection
        c.requestMethod = "POST"
        for ((k, v) in h) c.setRequestProperty(k, v)
        c.connectTimeout = 15000
        c.readTimeout = 20000
        c.doOutput = true
        c.outputStream.use { it.write(body.toByteArray()) }
        val code = c.responseCode
        if (code != 200) throw Exception("HTTP " + code + (if (code == 400 || code == 401 || code == 403) " (credenciais inválidas)" else ""))
        return c.inputStream.bufferedReader().readText()
    }

    var igdbToken = ""
    var igdbExp = 0L

    fun igdbAuth(id: String, sec: String): String {
        if (igdbToken.isNotEmpty() && System.currentTimeMillis() < igdbExp) return igdbToken
        val r = JSONObject(post("https://id.twitch.tv/oauth2/token?client_id=" + Uri.encode(id) + "&client_secret=" + Uri.encode(sec) + "&grant_type=client_credentials", HashMap(), ""))
        igdbToken = r.getString("access_token")
        igdbExp = System.currentTimeMillis() + (r.optLong("expires_in", 3600) - 300) * 1000
        return igdbToken
    }

    fun igdbGames(name: String, id: String, sec: String): JSONArray {
        val tok = igdbAuth(id, sec)
        val h = HashMap<String, String>()
        h["Client-ID"] = id
        h["Authorization"] = "Bearer " + tok
        h["Accept"] = "application/json"
        val q = "search \"" + name.replace("\"", " ") + "\"; fields name,cover.image_id,artworks.image_id,screenshots.image_id; limit 6;"
        return JSONArray(post("https://api.igdb.com/v4/games", h, q))
    }

    fun igdbItems(kind: String, g: JSONArray): JSONArray {
        val out = JSONArray()
        val base = "https://images.igdb.com/igdb/image/upload/t_"
        if (kind == "logo" || kind == "icon") return out
        val wantCover = kind == "cover" || kind == "bgp"
        val wantWide = kind != "cover"
        if (wantCover) {
            for (n in 0 until g.length()) {
                val c = g.getJSONObject(n).optJSONObject("cover") ?: continue
                val iid = c.getString("image_id")
                out.put(JSONObject().put("t", base + "cover_big/" + iid + ".jpg").put("u", base + "cover_big_2x/" + iid + ".jpg"))
            }
        }
        if (wantWide) {
            for (n in 0 until g.length()) {
                val o = g.getJSONObject(n)
                for (key in arrayOf("artworks", "screenshots")) {
                    val a = o.optJSONArray(key) ?: continue
                    for (m in 0 until a.length()) {
                        val iid = a.getJSONObject(m).getString("image_id")
                        out.put(JSONObject().put("t", base + "screenshot_med/" + iid + ".jpg").put("u", base + "1080p/" + iid + ".jpg"))
                    }
                }
            }
        }
        return out
    }

    fun sgdbItems(kind: String, name: String, key: String): JSONArray {
        val s = JSONObject(http("https://www.steamgriddb.com/api/v2/search/autocomplete/" + Uri.encode(name), key)).getJSONArray("data")
        val out = JSONArray()
        if (s.length() == 0) return out
        val gid = s.getJSONObject(0).getInt("id")
        val urls = ArrayList<String>()
        if (kind == "cover" || kind == "bgp") urls.add("https://www.steamgriddb.com/api/v2/grids/game/" + gid + "?dimensions=600x900,342x482,660x930")
        if (kind == "bg" || kind == "bgp" || kind == "hero") urls.add("https://www.steamgriddb.com/api/v2/heroes/game/" + gid)
        if (kind == "logo") urls.add("https://www.steamgriddb.com/api/v2/logos/game/" + gid)
        if (kind == "icon") urls.add("https://www.steamgriddb.com/api/v2/icons/game/" + gid)
        for (u in urls) {
            val d = JSONObject(http(u, key)).getJSONArray("data")
            for (n in 0 until minOf(d.length(), 24)) {
                val o = d.getJSONObject(n)
                out.put(JSONObject().put("t", o.optString("thumb", o.getString("url"))).put("u", o.getString("url")))
            }
        }
        return out
    }

    fun saveImg(u: String, w: Int, tag: String): String {
        val bmp = BitmapFactory.decodeStream(URL(u).openStream()) ?: throw Exception("imagem inválida")
        val tw = if (bmp.width < w) bmp.width else w
        val sc = Bitmap.createScaledBitmap(bmp, tw, (bmp.height * tw.toFloat() / bmp.width).toInt(), true)
        val dir = File(filesDir, "img")
        dir.mkdirs()
        val png = tag == "logo" || tag == "icon"
        val f = File(dir, tag + "_" + System.currentTimeMillis() + (if (png) ".png" else ".jpg"))
        f.outputStream().use { if (png) sc.compress(Bitmap.CompressFormat.PNG, 100, it) else sc.compress(Bitmap.CompressFormat.JPEG, 86, it) }
        return "file://" + f.absolutePath
    }

    fun findAct(pkg: String, suffix: String): String? {
        try {
            val pi = packageManager.getPackageInfo(pkg, PackageManager.GET_ACTIVITIES)
            for (a in pi.activities ?: emptyArray()) {
                if (a.name.endsWith(suffix)) return a.name
            }
        } catch (e: Exception) {}
        return null
    }

    fun scanFiles(tree: Uri, docId: String, depth: Int, out: JSONArray) {
        val kids = DocumentsContract.buildChildDocumentsUriUsingTree(tree, docId)
        val cols = arrayOf(DocumentsContract.Document.COLUMN_DOCUMENT_ID, DocumentsContract.Document.COLUMN_DISPLAY_NAME, DocumentsContract.Document.COLUMN_MIME_TYPE, DocumentsContract.Document.COLUMN_SIZE, DocumentsContract.Document.COLUMN_LAST_MODIFIED)
        contentResolver.query(kids, cols, null, null, null)?.use { c ->
            while (c.moveToNext()) {
                val id = c.getString(0)
                val nm = c.getString(1) ?: ""
                if (c.getString(2) == DocumentsContract.Document.MIME_TYPE_DIR) {
                    if (depth < 3) scanFiles(tree, id, depth + 1, out)
                } else {
                    val low = nm.lowercase()
                    if ((low.endsWith(".json") || low.endsWith(".jsonl")) && !c.isNull(3) && c.getLong(3) <= 2L * 1024 * 1024 && out.length() < 300) {
                        out.put(JSONObject().put("name", nm).put("uri", DocumentsContract.buildDocumentUriUsingTree(tree, id).toString()).put("size", c.getLong(3)).put("mtime", if (c.isNull(4)) 0L else c.getLong(4)))
                    }
                }
            }
        }
    }

    fun walk(tree: Uri, docId: String, depth: Int, out: JSONArray) {
        val kids = DocumentsContract.buildChildDocumentsUriUsingTree(tree, docId)
        val cols = arrayOf(DocumentsContract.Document.COLUMN_DOCUMENT_ID, DocumentsContract.Document.COLUMN_DISPLAY_NAME, DocumentsContract.Document.COLUMN_MIME_TYPE)
        contentResolver.query(kids, cols, null, null, null)?.use { c ->
            while (c.moveToNext()) {
                val id = c.getString(0)
                val nm = c.getString(1)
                if (c.getString(2) == DocumentsContract.Document.MIME_TYPE_DIR) {
                    if (depth < 2) walk(tree, id, depth + 1, out)
                } else {
                    out.put(JSONObject().put("name", nm).put("uri", DocumentsContract.buildDocumentUriUsingTree(tree, id).toString()).put("path", idToPath(tree.authority, id)))
                }
            }
        }
    }

    override fun onActivityResult(req: Int, res: Int, data: Intent?) {
        if (req == 1) {
            chooser?.onReceiveValue(WebChromeClient.FileChooserParams.parseResult(res, data))
            chooser = null
        } else if (req == 2) {
            val u = data?.data
            if (res == RESULT_OK && u != null) {
                try { contentResolver.takePersistableUriPermission(u, Intent.FLAG_GRANT_READ_URI_PERMISSION) } catch (e: Exception) {}
                val nm = Uri.decode(u.lastPathSegment ?: "jogo").substringAfterLast('/').substringAfterLast(':')
                val js = "window.onRom(" + JSONObject.quote(u.toString()) + "," + JSONObject.quote(toPath(u)) + "," + JSONObject.quote(nm) + ")"
                web.evaluateJavascript(js, null)
            }
        } else if (req == 3) {
            val u = data?.data
            if (res == RESULT_OK && u != null) {
                try { contentResolver.takePersistableUriPermission(u, Intent.FLAG_GRANT_READ_URI_PERMISSION) } catch (e: Exception) {}
                prefs.edit().putString("roms", u.toString()).apply()
                web.evaluateJavascript("window.onFolder()", null)
            }
        } else if (req == 4) {
            val u = data?.data
            if (res == RESULT_OK && u != null) {
                var err = ""
                try {
                    contentResolver.openOutputStream(u, "wt")?.use { it.write((pendingSave ?: "").toByteArray()) }
                } catch (e: Exception) {
                    err = e.message ?: "erro"
                }
                runJs("window.onSaved(" + (if (err.isEmpty()) "true" else "false") + "," + JSONObject.quote(err) + ")")
            } else {
                runJs("window.onSaved(false,\"cancelado\")")
            }
            pendingSave = null
        } else if (req == 5) {
            val u = data?.data
            if (res == RESULT_OK && u != null) {
                var txt = ""
                var err = ""
                try {
                    val b = contentResolver.openInputStream(u)?.use { it.readBytes() } ?: ByteArray(0)
                    if (b.size > 8 * 1024 * 1024) err = "arquivo muito grande" else txt = String(b, Charsets.UTF_8)
                } catch (e: Exception) {
                    err = e.message ?: "erro"
                }
                val nm = Uri.decode(u.lastPathSegment ?: "arquivo").substringAfterLast('/').substringAfterLast(':')
                runJs("window.onOpened(" + JSONObject.quote(nm) + "," + JSONObject.quote(txt) + "," + JSONObject.quote(err) + ")")
            } else {
                runJs("window.onOpened(\"\",\"\",\"cancelado\")")
            }
        } else if (req == 6) {
            val u = data?.data
            if (res == RESULT_OK && u != null) {
                try { contentResolver.takePersistableUriPermission(u, Intent.FLAG_GRANT_READ_URI_PERMISSION) } catch (e: Exception) {}
                prefs.edit().putString("dir_" + pendingTag, u.toString()).apply()
                runJs("window.onDir(" + JSONObject.quote(pendingTag) + ")")
            }
        } else super.onActivityResult(req, res, data)
    }

    fun toPath(u: Uri): String {
        try {
            val id = DocumentsContract.getDocumentId(u)
            if (u.authority == "com.android.externalstorage.documents") {
                val p = id.split(":", limit = 2)
                if (p.size == 2) return if (p[0] == "primary") "/storage/emulated/0/" + p[1] else "/storage/" + p[0] + "/" + p[1]
            }
            if (id.startsWith("raw:")) return id.substring(4)
        } catch (e: Exception) {}
        return ""
    }

    fun http(u: String, key: String): String {
        val c = URL(u).openConnection() as HttpURLConnection
        c.setRequestProperty("Authorization", "Bearer " + key)
        c.connectTimeout = 15000
        c.readTimeout = 20000
        if (c.responseCode != 200) throw Exception("HTTP " + c.responseCode + (if (c.responseCode == 401) " (chave inválida)" else ""))
        return c.inputStream.bufferedReader().readText()
    }

    fun img(u: String, w: Int): String {
        val bmp = BitmapFactory.decodeStream(URL(u).openStream()) ?: return ""
        val sc = Bitmap.createScaledBitmap(bmp, w, (bmp.height * w.toFloat() / bmp.width).toInt(), true)
        val o = ByteArrayOutputStream()
        sc.compress(Bitmap.CompressFormat.JPEG, 78, o)
        return "data:image/jpeg;base64," + Base64.encodeToString(o.toByteArray(), Base64.NO_WRAP)
    }

    fun icon(d: Drawable): String {
        val bmp = Bitmap.createBitmap(96, 96, Bitmap.Config.ARGB_8888)
        d.setBounds(0, 0, 96, 96)
        d.draw(Canvas(bmp))
        val o = ByteArrayOutputStream()
        bmp.compress(Bitmap.CompressFormat.PNG, 100, o)
        return "data:image/png;base64," + Base64.encodeToString(o.toByteArray(), Base64.NO_WRAP)
    }

    inner class Bridge {
        @JavascriptInterface
        fun apps(): String {
            val pm = packageManager
            val i = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
            val out = JSONArray()
            for (r in pm.queryIntentActivities(i, 0)) {
                val pkg = r.activityInfo.packageName
                if (pkg == packageName) continue
                out.put(JSONObject().put("name", r.loadLabel(pm).toString()).put("pkg", pkg).put("icon", icon(r.loadIcon(pm))))
            }
            return out.toString()
        }

        @JavascriptInterface
        fun launch(pkg: String): Boolean {
            val li = packageManager.getLaunchIntentForPackage(pkg) ?: return false
            startActivity(li)
            return true
        }

        @JavascriptInterface
        fun dbQuery(sql: String, args: String): String {
            return try {
                db.query(sql, JSONArray(args)).toString()
            } catch (e: Exception) {
                JSONObject().put("error", e.message ?: "erro").toString()
            }
        }

        @JavascriptInterface
        fun dbExec(sql: String, args: String): String {
            return try {
                db.exec(sql, JSONArray(args))
                "ok"
            } catch (e: Exception) {
                e.message ?: "erro"
            }
        }

        @JavascriptInterface
        fun dbBatch(stmts: String): String {
            return try {
                db.batch(JSONArray(stmts))
                "ok"
            } catch (e: Exception) {
                e.message ?: "erro"
            }
        }

        @JavascriptInterface
        fun dbInfo(): String {
            return try {
                db.info().toString()
            } catch (e: Exception) {
                "{}"
            }
        }

        @JavascriptInterface
        fun request(id: Int, method: String, url: String, headers: String, body: String) {
            thread {
                var status = 0
                var text = ""
                var err = ""
                try {
                    if (!url.startsWith("https://")) throw Exception("somente https")
                    val c = URL(url).openConnection() as HttpURLConnection
                    c.requestMethod = method
                    c.setRequestProperty("User-Agent", "VORTEX/alpha0.0.16 (Android)")
                    c.connectTimeout = 15000
                    c.readTimeout = 25000
                    val h = JSONObject(if (headers.isEmpty()) "{}" else headers)
                    for (k in h.keys()) c.setRequestProperty(k, h.getString(k))
                    if (body.isNotEmpty() || method == "POST") {
                        c.doOutput = true
                        c.outputStream.use { it.write(body.toByteArray()) }
                    }
                    status = c.responseCode
                    val s = if (status >= 400) c.errorStream else c.inputStream
                    text = s?.bufferedReader()?.use { it.readText() } ?: ""
                    if (text.length > 2000000) text = text.substring(0, 2000000)
                } catch (e: Exception) {
                    err = e.message ?: "erro"
                }
                runJs("window.onHttp(" + id + "," + status + "," + JSONObject.quote(text) + "," + JSONObject.quote(err) + ")")
            }
        }

        @JavascriptInterface
        fun openUrl(u: String): Boolean {
            if (!u.startsWith("https://")) return false
            return try {
                startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(u)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                true
            } catch (e: Exception) {
                false
            }
        }

        @JavascriptInterface
        fun saveFile(name: String, mime: String, content: String) {
            pendingSave = content
            runOnUiThread {
                val i = Intent(Intent.ACTION_CREATE_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType(mime).putExtra(Intent.EXTRA_TITLE, name)
                startActivityForResult(i, 4)
            }
        }

        @JavascriptInterface
        fun openFile() {
            runOnUiThread {
                val i = Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType("*/*")
                startActivityForResult(i, 5)
            }
        }

        @JavascriptInterface
        fun pickDir(tag: String) {
            pendingTag = tag
            runOnUiThread {
                val i = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
                startActivityForResult(i, 6)
            }
        }

        @JavascriptInterface
        fun dirName(tag: String): String {
            return this@MainActivity.dirName(tag)
        }

        @JavascriptInterface
        fun scanDir(tag: String): String {
            val t = prefs.getString("dir_" + tag, null) ?: return "[]"
            val tree = Uri.parse(t)
            val out = JSONArray()
            try { scanFiles(tree, DocumentsContract.getTreeDocumentId(tree), 0, out) } catch (e: Exception) {}
            return out.toString()
        }

        @JavascriptInterface
        fun readUri(u: String): String {
            return try {
                val b = contentResolver.openInputStream(Uri.parse(u))?.use { it.readBytes() } ?: ByteArray(0)
                if (b.size > 2 * 1024 * 1024) "" else String(b, Charsets.UTF_8)
            } catch (e: Exception) {
                ""
            }
        }

        @JavascriptInterface
        fun storageInfo(): String {
            var n = 0
            var b = 0L
            File(filesDir, "img").listFiles()?.forEach {
                n++
                b += it.length()
            }
            return JSONObject().put("imgCount", n).put("imgBytes", b).toString()
        }

        @JavascriptInterface
        fun clearImages(): Int {
            var n = 0
            File(filesDir, "img").listFiles()?.forEach { if (it.delete()) n++ }
            return n
        }

        @JavascriptInterface
        fun installedPkgs(): String {
            val i = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
            val out = JSONArray()
            for (r in packageManager.queryIntentActivities(i, 0)) out.put(r.activityInfo.packageName)
            return out.toString()
        }

        @JavascriptInterface
        fun version(): String {
            return try { packageManager.getPackageInfo(packageName, 0).versionName ?: "" } catch (e: Exception) { "" }
        }

        @JavascriptInterface
        fun folderName(): String {
            val t = prefs.getString("roms", null) ?: return ""
            try {
                val n = DocumentsContract.getTreeDocumentId(Uri.parse(t)).substringAfterLast('/').substringAfterLast(':')
                return if (n.isEmpty()) "ROMs" else n
            } catch (e: Exception) {
                return "ROMs"
            }
        }

        @JavascriptInterface
        fun pickFolder() {
            runOnUiThread {
                val i = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
                startActivityForResult(i, 3)
            }
        }

        @JavascriptInterface
        fun listRoms(): String {
            val out = JSONArray()
            val t = prefs.getString("roms", null) ?: return "[]"
            val tree = Uri.parse(t)
            try { walk(tree, DocumentsContract.getTreeDocumentId(tree), 0, out) } catch (e: Exception) {}
            return out.toString()
        }

        @JavascriptInterface
        fun pickRom() {
            runOnUiThread {
                val i = Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType("*/*")
                    .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
                val t = prefs.getString("roms", null)
                if (t != null && Build.VERSION.SDK_INT >= 26) i.putExtra(DocumentsContract.EXTRA_INITIAL_URI, Uri.parse(t))
                startActivityForResult(i, 2)
            }
        }

        @JavascriptInterface
        fun launchEmu(pkg: String, mode: String, uri: String, path: String, comp: String, extra: String): String {
            try {
                if (packageManager.getLaunchIntentForPackage(pkg) == null) return "emulador não instalado (" + pkg + ")"
                if (mode == "tech") {
                    val cls = if (comp.isNotEmpty()) comp else (findAct(pkg, ".EmulationActivity") ?: "org.yuzu.yuzu_emu.activities.EmulationActivity")
                    val i = Intent("android.nfc.action.TECH_DISCOVERED").setClassName(pkg, cls).setData(Uri.parse(uri))
                    i.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
                    startActivity(i)
                    return "ok"
                }
                if (mode == "exturi") {
                    val u = Uri.parse(uri)
                    val auth = u.authority ?: return "endereço inválido"
                    val id = DocumentsContract.getDocumentId(u)
                    val parent = if (id.contains('/')) id.substringBeforeLast('/') else id.substringBefore(':') + ":"
                    val v = DocumentsContract.buildDocumentUriUsingTree(DocumentsContract.buildTreeDocumentUri(auth, parent), id).toString()
                    val cls = if (comp.isNotEmpty()) comp else (findAct(pkg, ".EmulationActivity") ?: "xyz.aethersx2.android.EmulationActivity")
                    val key = if (extra.isNotEmpty()) extra else "bootPath"
                    val i = Intent(Intent.ACTION_MAIN).setClassName(pkg, cls).putExtra(key, v)
                    i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    startActivity(i)
                    return "ok"
                }
                if (mode == "extra") {
                    if (path.isEmpty() || comp.isEmpty() || extra.isEmpty()) return "caminho, classe ou extra vazio"
                    val i = Intent(Intent.ACTION_MAIN).setClassName(pkg, comp).putExtra(extra, path)
                    i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    startActivity(i)
                    return "ok"
                }
                val u = Uri.parse(uri)
                val t = contentResolver.getType(u) ?: "application/octet-stream"
                val cn = packageManager.getLaunchIntentForPackage(pkg)?.component
                val tries = ArrayList<Intent>()
                tries.add(Intent(Intent.ACTION_VIEW).setData(u).setPackage(pkg))
                tries.add(Intent(Intent.ACTION_VIEW).setDataAndType(u, t).setPackage(pkg))
                if (cn != null) {
                    tries.add(Intent(Intent.ACTION_VIEW).setData(u).setComponent(cn))
                    tries.add(Intent(Intent.ACTION_VIEW).setDataAndType(u, t).setComponent(cn))
                }
                var err = "erro"
                for (x in tries) {
                    x.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                    try {
                        startActivity(x)
                        return "ok"
                    } catch (e: Exception) {
                        err = e.message ?: "erro"
                    }
                }
                return err
            } catch (e: Exception) {
                return e.message ?: "erro"
            }
        }

        @JavascriptInterface
        fun cover(id: String, name: String, key: String, tid: String, tsec: String) {
            thread {
                var c = ""
                var err = ""
                try {
                    if (key.isNotEmpty()) {
                        try {
                            val l = sgdbItems("cover", name, key)
                            if (l.length() > 0) c = saveImg(l.getJSONObject(0).getString("u"), 600, id + "_c")
                        } catch (e: Exception) {
                            err = e.message ?: "erro"
                        }
                    }
                    if (c.isEmpty() && tid.isNotEmpty() && tsec.isNotEmpty()) {
                        val l = igdbItems("cover", igdbGames(name, tid, tsec))
                        if (l.length() > 0) {
                            c = saveImg(l.getJSONObject(0).getString("u"), 600, id + "_c")
                            err = ""
                        }
                    }
                    if (c.isEmpty() && err.isEmpty()) err = "sem resultado"
                } catch (e: Exception) {
                    err = e.message ?: "erro"
                }
                runJs("window.onCover(" + JSONObject.quote(id) + "," + JSONObject.quote(c) + "," + JSONObject.quote(err) + ")")
            }
        }

        @JavascriptInterface
        fun search(sid: Int, kind: String, name: String, sg: String, tid: String, tsec: String) {
            if (sg.isNotEmpty()) {
                thread {
                    var items = JSONArray()
                    var err = ""
                    try { items = sgdbItems(kind, name, sg) } catch (e: Exception) { err = e.message ?: "erro" }
                    runJs("window.onResults(" + sid + "," + JSONObject.quote(kind) + ",\"SteamGridDB\"," + items.toString() + "," + JSONObject.quote(err) + ")")
                }
            }
            if (tid.isNotEmpty() && tsec.isNotEmpty()) {
                thread {
                    var items = JSONArray()
                    var err = ""
                    try { items = igdbItems(kind, igdbGames(name, tid, tsec)) } catch (e: Exception) { err = e.message ?: "erro" }
                    runJs("window.onResults(" + sid + "," + JSONObject.quote(kind) + ",\"IGDB\"," + items.toString() + "," + JSONObject.quote(err) + ")")
                }
            }
        }

        @JavascriptInterface
        fun pickImage(kind: String, url: String) {
            thread {
                var d = ""
                var err = ""
                try { d = saveImg(url, if (kind == "cover") 600 else if (kind == "logo") 800 else if (kind == "icon") 256 else 1600, kind) } catch (e: Exception) { err = e.message ?: "erro" }
                runJs("window.onPicked(" + JSONObject.quote(kind) + "," + JSONObject.quote(d) + "," + JSONObject.quote(err) + ")")
            }
        }
    }
}
EOF_FILE
cat > app/src/main/java/com/meu/launcher/Db.kt <<'EOF_FILE'
package com.meu.launcher

import android.content.Context
import android.database.Cursor
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import org.json.JSONArray
import org.json.JSONObject

// Banco central do VORTEX (SQLite). Compatível com o SQLite do Android 7 em diante.
class Db(private val ctx: Context) : SQLiteOpenHelper(ctx, "vortex.db", null, 2) {
    override fun onCreate(db: SQLiteDatabase) {
        db.execSQL("CREATE TABLE games(id TEXT PRIMARY KEY, ord INTEGER, name TEXT NOT NULL, pkg TEXT, platform TEXT, data TEXT NOT NULL)")
        db.execSQL("CREATE TABLE achievements(id INTEGER PRIMARY KEY AUTOINCREMENT, game_id TEXT NOT NULL, source TEXT NOT NULL, ext_id TEXT NOT NULL, title TEXT, description TEXT, points INTEGER DEFAULT 0, secret INTEGER DEFAULT 0, badge TEXT, order_idx INTEGER DEFAULT 0, unlocked INTEGER DEFAULT 0, unlocked_at INTEGER, hardcore INTEGER DEFAULT 0, extra TEXT, UNIQUE(game_id, source, ext_id))")
        db.execSQL("CREATE INDEX idx_ach_game ON achievements(game_id)")
        db.execSQL("CREATE TABLE links(game_id TEXT NOT NULL, source TEXT NOT NULL, ext_game_id TEXT NOT NULL, title TEXT, console_id INTEGER, console_name TEXT, image TEXT, num_ach INTEGER, linked_at INTEGER, meta TEXT, PRIMARY KEY(game_id, source))")
        db.execSQL("CREATE TABLE history(id INTEGER PRIMARY KEY AUTOINCREMENT, game_id TEXT, source TEXT, ext_id TEXT, title TEXT, at INTEGER, kind TEXT)")
        db.execSQL("CREATE TABLE sync_runs(id INTEGER PRIMARY KEY AUTOINCREMENT, source TEXT, game_id TEXT, at INTEGER, ok INTEGER, message TEXT)")
        db.execSQL("CREATE TABLE cache(key TEXT PRIMARY KEY, value TEXT, fetched INTEGER)")
        db.execSQL("CREATE TABLE kv(key TEXT PRIMARY KEY, value TEXT)")
        db.execSQL("CREATE TABLE IF NOT EXISTS game_meta(game_id TEXT PRIMARY KEY, data TEXT, fetched INTEGER)")
    }

    override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) {
        if (oldVersion < 2) db.execSQL("CREATE TABLE IF NOT EXISTS game_meta(game_id TEXT PRIMARY KEY, data TEXT, fetched INTEGER)")
    }

    private fun bind(args: JSONArray): Array<Any?> {
        val a = arrayOfNulls<Any>(args.length())
        for (i in 0 until args.length()) {
            val v = args.get(i)
            a[i] = if (v == JSONObject.NULL) null else if (v is Boolean) (if (v) 1L else 0L) else if (v is Int) v.toLong() else v
        }
        return a
    }

    fun query(sql: String, args: JSONArray): JSONArray {
        val sa = Array(args.length()) { i ->
            val v = args.get(i)
            if (v == JSONObject.NULL) "" else v.toString()
        }
        val out = JSONArray()
        readableDatabase.rawQuery(sql, sa).use { c ->
            val n = c.columnCount
            while (c.moveToNext()) {
                val o = JSONObject()
                for (i in 0 until n) {
                    val name = c.getColumnName(i)
                    when (c.getType(i)) {
                        Cursor.FIELD_TYPE_NULL -> o.put(name, JSONObject.NULL)
                        Cursor.FIELD_TYPE_INTEGER -> o.put(name, c.getLong(i))
                        Cursor.FIELD_TYPE_FLOAT -> o.put(name, c.getDouble(i))
                        else -> o.put(name, c.getString(i))
                    }
                }
                out.put(o)
            }
        }
        return out
    }

    fun exec(sql: String, args: JSONArray) {
        writableDatabase.execSQL(sql, bind(args))
    }

    fun batch(stmts: JSONArray): Int {
        val db = writableDatabase
        db.beginTransaction()
        try {
            for (i in 0 until stmts.length()) {
                val s = stmts.getJSONObject(i)
                db.execSQL(s.getString("sql"), bind(s.optJSONArray("args") ?: JSONArray()))
            }
            db.setTransactionSuccessful()
        } finally {
            db.endTransaction()
        }
        return stmts.length()
    }

    private fun count(table: String): Long {
        return readableDatabase.rawQuery("SELECT COUNT(*) FROM " + table, null).use { c ->
            if (c.moveToFirst()) c.getLong(0) else 0L
        }
    }

    fun info(): JSONObject {
        val o = JSONObject()
        o.put("bytes", ctx.getDatabasePath("vortex.db").length())
        for (t in arrayOf("games", "achievements", "links", "history", "sync_runs", "cache", "game_meta")) o.put(t, count(t))
        return o
    }
}
EOF_FILE
cat > app/src/main/assets/index.html <<'EOF_FILE'
<!DOCTYPE html>
<html lang="pt-BR">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<meta name="theme-color" content="#0b1118">
<title>Meus Jogos</title>
<style>
:root{--ac:#1a9fff;--bg:#0b1118;--tx:#e8eef5;--mu:#8b9bb0;--card:#1a2330;color-scheme:dark;box-sizing:border-box;padding-top:env(safe-area-inset-top,0px);padding-bottom:env(safe-area-inset-bottom,0px)}
*{box-sizing:border-box;-webkit-tap-highlight-color:transparent;user-select:none;-webkit-user-select:none}
html,body{height:100%;margin:0;background:var(--bg);color:var(--tx);font-family:"Motiva Sans","Segoe UI",Roboto,Helvetica,Arial,sans-serif;overflow:hidden;overscroll-behavior:none}
html{scroll-padding-top:env(safe-area-inset-top,0px)}
.bg{position:fixed;inset:0;background-size:cover;background-position:center;opacity:0;transform:scale(1.08);transition:opacity .2s ease,transform 1s ease;filter:saturate(1.15)}
.bg.on{opacity:1;transform:scale(1)}
.shade{position:fixed;inset:0;background:linear-gradient(180deg,rgba(8,12,18,.55) 0%,rgba(8,12,18,.1) 30%,rgba(8,12,18,.75) 65%,rgba(8,12,18,.97) 100%)}
canvas{position:fixed;inset:0;width:100%;height:100%;pointer-events:none}
#app{position:relative;height:100%;display:flex;flex-direction:column;padding:0 0 10px}
.top{display:flex;align-items:center;justify-content:flex-end;gap:16px;padding:12px 18px;font-size:15px;font-weight:600;position:relative;z-index:6}
.top .logo{margin-right:auto;font-size:15px;letter-spacing:.3px;color:var(--mu)}
.bat{display:flex;align-items:center;gap:6px}
.bat i{width:26px;height:12px;border:2px solid var(--tx);border-radius:3px;position:relative;display:block}
.bat i b{position:absolute;inset:1px;background:#4cd964;border-radius:1px;width:70%}
.bat i::after{content:"";position:absolute;right:-5px;top:2px;width:3px;height:4px;background:var(--tx);border-radius:0 2px 2px 0}
.avatar{width:34px;height:34px;border-radius:8px;background:linear-gradient(135deg,var(--ac),#7a3cff);display:grid;place-items:center;font-size:18px;border:0;color:#fff}
.mid{flex:1;display:flex;flex-direction:column;justify-content:flex-end;min-height:0}
.sect{padding:0 22px 8px;font-size:15px;font-weight:700;color:var(--tx);opacity:.9}
#row{display:flex;align-items:center;gap:12px;overflow-x:auto;scroll-snap-type:x mandatory;padding:52px calc(50vw - var(--cw)/2);margin:-30px 0;scrollbar-width:none;-webkit-overflow-scrolling:touch;--cw:clamp(96px,22vh,170px)}
#row::-webkit-scrollbar{display:none}
.card{flex:0 0 var(--cw);height:calc(var(--cw)*1.5);border-radius:6px;background-size:cover;background-position:center;scroll-snap-align:center;position:relative;overflow:hidden;transform:scale(.88);opacity:.72;transition:transform .16s cubic-bezier(.2,.8,.2,1),opacity .16s,box-shadow .16s;box-shadow:0 6px 18px rgba(0,0,0,.5)}
.card.sel{transform:scale(1.14);opacity:1;box-shadow:0 0 0 3px #fff,0 0 28px 4px var(--ac),0 14px 30px rgba(0,0,0,.6);z-index:2}
.card .ini{position:absolute;inset:0;display:grid;place-items:center;font-size:calc(var(--cw)*.5);font-weight:800;color:rgba(255,255,255,.85);text-shadow:0 4px 18px rgba(0,0,0,.4)}
.card .nm{position:absolute;left:0;right:0;bottom:0;padding:18px 8px 8px;font-size:12px;font-weight:700;text-align:center;background:linear-gradient(transparent,rgba(0,0,0,.8))}
.card.add{background:rgba(255,255,255,.07);border:2px dashed rgba(255,255,255,.3);display:grid;place-items:center;font-size:40px;color:var(--mu)}
.card.go{animation:go .28s ease forwards}
@keyframes go{to{transform:scale(1.6);opacity:0}}
.info{padding:0 22px;min-height:84px;display:flex;align-items:center;gap:14px;transition:opacity .3s}
.info .t{flex:1;min-width:0}
.info h2{margin:0;font-size:20px;line-height:1.2;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.info p{margin:4px 0 0;font-size:13px;color:var(--mu)}
.play{border:0;background:linear-gradient(180deg,#5ee37c,#2fae52);color:#05260f;font-weight:800;font-size:16px;padding:12px 26px;border-radius:6px;box-shadow:0 6px 18px rgba(47,174,82,.4);transition:transform .15s}
.play:active{transform:scale(.94)}
.tabs{display:flex;justify-content:center;gap:28px;padding:10px 0 6px;font-size:14px;font-weight:700;color:var(--mu)}
.tabs button{background:none;border:0;color:inherit;font:inherit;padding:6px 4px;border-bottom:2px solid transparent;transition:color .2s,border-color .2s}
.tabs button.on{color:var(--tx);border-color:var(--ac)}
.hint{text-align:center;font-size:11px;color:var(--mu);opacity:.7;padding-bottom:4px}
#sheet,#msheet,#lsheet,#csheet,#asheet,#rsheet,#vsheet{position:fixed;inset:0;background:rgba(0,0,0,.6);display:flex;align-items:flex-end;justify-content:center;opacity:0;pointer-events:none;transition:opacity .25s;z-index:10}
#sheet.open,#msheet.open,#lsheet.open,#csheet.open,#asheet.open,#rsheet.open,#vsheet.open{opacity:1;pointer-events:auto}
.panel{width:min(520px,100%);max-height:92%;overflow:auto;background:#141c27;border-radius:16px 16px 0 0;padding:18px 18px calc(18px + env(safe-area-inset-bottom,0px));transform:translateY(100%);transition:transform .35s cubic-bezier(.2,.8,.2,1);user-select:text}
#sheet.open .panel,#msheet.open .panel,#lsheet.open .panel,#csheet.open .panel,#asheet.open .panel,#rsheet.open .panel,#vsheet.open .panel{transform:none}
.panel h3{margin:0 0 12px;font-size:18px}
label{display:block;font-size:12px;color:var(--mu);margin:12px 0 5px}
input[type=text]{width:100%;padding:12px;border-radius:8px;border:1px solid #2b3a4e;background:#0d141d;color:var(--tx);font-size:16px}
input[type=range]{width:100%}
.row2{display:flex;gap:10px}
.fbtn{flex:1;padding:12px;border-radius:8px;border:1px dashed #3a4c63;background:#0d141d;color:var(--tx);font-size:14px;text-align:center}
.fbtn.ok{border-style:solid;border-color:#2fae52}
.acts{display:flex;gap:10px;margin-top:18px}
.acts button{flex:1;padding:13px;border-radius:8px;border:0;font-size:15px;font-weight:700}
.b-s{background:var(--ac);color:#fff}.b-c{background:#243244;color:var(--tx)}.b-d{background:#5a1f26;color:#ffb3ba;flex:0 0 auto!important}
.small{font-size:12px;color:var(--mu);margin-top:8px;line-height:1.4}
#toast{position:fixed;left:50%;top:calc(60px + env(safe-area-inset-top,0px));transform:translate(-50%,-12px);max-width:70vw;background:#1d2836;padding:9px 16px;border-radius:18px;font-size:13px;line-height:1.3;text-align:center;opacity:0;transition:.25s;z-index:30;pointer-events:none}
#toast.on{opacity:1;transform:translate(-50%,0)}
@media (orientation:landscape) and (max-height:520px){.top{padding:6px 18px}.sect,.hint{display:none}#row{--cw:clamp(90px,40vh,210px);padding-block:48px;margin-block:-30px}.info{min-height:60px}.tabs{position:fixed;top:calc(10px + env(safe-area-inset-top,0px));left:50%;transform:translateX(-50%);padding:0;gap:22px;z-index:7}}
@media (prefers-reduced-motion:reduce){*{transition-duration:.01s!important;animation-duration:.01s!important}}
.ico{width:56%;border-radius:22%;box-shadow:0 6px 18px rgba(0,0,0,.5)}
.apps{max-height:40vh;overflow:auto;margin-top:10px}
.ap{display:flex;align-items:center;gap:10px;padding:8px 4px;border-bottom:1px solid #243244;font-size:15px;margin:0;color:var(--tx)}
.ap img{width:36px;height:36px;border-radius:8px}
.ap span{flex:1}
.sel{width:100%;padding:12px;border-radius:8px;border:1px solid #2b3a4e;background:#0d141d;color:var(--tx);font-size:16px}
#fadv input{margin-top:8px}
.ap{cursor:pointer}
.seg{display:flex;gap:8px;margin:10px 0 2px}
.seg button{flex:1;padding:11px;border-radius:8px;border:1px solid #2b3a4e;background:#0d141d;color:var(--mu);font-size:14px;font-weight:700}
.seg button.on{background:var(--ac);border-color:var(--ac);color:#fff}
.card .cv{position:absolute;inset:0;width:100%;height:100%;object-fit:cover;object-position:center top;display:block;pointer-events:none}
.card.fit::before{content:"";position:absolute;inset:-12%;background:var(--fi) center/cover;filter:blur(16px) brightness(.7)}
.card.fit .cv{object-fit:contain;object-position:center}
.tabs2{display:flex;gap:8px;margin:2px 0 10px}
.tabs2 button{flex:1;padding:10px;border-radius:8px;border:0;background:#0d141d;color:var(--mu);font-weight:700;font-size:14px}
.tabs2 button.on{background:var(--ac);color:#fff}
.grid{display:grid;gap:8px;margin-top:10px;max-height:50vh;overflow:auto;grid-template-columns:repeat(auto-fill,minmax(104px,1fr))}
.grid.gbg{grid-template-columns:repeat(auto-fill,minmax(170px,1fr))}
.gi{position:relative;border-radius:8px;overflow:hidden;border:2px solid transparent;background:#0d141d;cursor:pointer;aspect-ratio:2/3}
.grid.gbg .gi{aspect-ratio:16/9}
.gi img{width:100%;height:100%;object-fit:cover;display:block}
.gi span{position:absolute;left:4px;bottom:4px;font-size:10px;font-weight:700;padding:2px 6px;border-radius:6px;background:rgba(0,0,0,.65)}
.gi.busy{opacity:.45}
.gi.chosen{border-color:#4cd964}
.row2 input[type=text]{flex:1}
.nav{position:fixed;top:50%;transform:translateY(-50%);width:46px;height:68px;border:0;border-radius:12px;background:rgba(0,0,0,.4);color:#fff;font-size:34px;line-height:1;z-index:6;backdrop-filter:blur(4px);-webkit-backdrop-filter:blur(4px);transition:transform .12s,background .2s}
.nav:active{transform:translateY(-50%) scale(.9);background:rgba(0,0,0,.65)}
.nav.l{left:calc(8px + env(safe-area-inset-left,0px))}
.nav.r{right:calc(8px + env(safe-area-inset-right,0px))}
</style>
<link rel="stylesheet" href="css/nav.css">
<link rel="stylesheet" href="css/achievements.css">
<link rel="stylesheet" href="css/settings.css">
<link rel="stylesheet" href="css/gamehub.css">
<script src="js/db.js"></script>
</head>
<body>
<div class="bg" id="b0"></div><div class="bg" id="b1"></div>
<div class="shade"></div>
<canvas id="fx"></canvas>
<button class="nav l" id="bprev" aria-label="Jogo anterior">‹</button><button class="nav r" id="bnext" aria-label="Próximo jogo">›</button>
<div id="app">
  <div class="top">
    <button class="mbtn" id="navbtn" aria-label="Abrir menu"><svg viewBox="0 0 24 24" aria-hidden="true"><path d="M3 6h18v2H3V6zm0 5h18v2H3v-2zm0 5h18v2H3v-2z"/></svg></button>
    <span class="logo"><b>VORTEX</b><small id="ver"></small></span>
    <span id="clock">--:--</span>
    <span class="bat"><i><b id="bl"></b></i></span>
    <button class="avatar" id="mn" aria-label="Menu">☰</button>
    <button class="avatar" id="cfg" aria-label="Adicionar jogo">+</button>
  </div>
  <div class="mid">
    <div class="sect" id="sect">Jogos recentes</div>
    <div id="row"></div>
    <div class="info"><div class="t"><h2 id="tt">—</h2><p id="mt"></p></div><button class="play ghost" id="dt">Detalhes</button><button class="play" id="pl">Jogar</button></div>
    <div class="tabs" id="tabs"><button data-t="rec" class="on">Recentes</button><button data-t="fav">Favoritos</button><button data-t="all">Todos</button></div>
    <div class="hint">Deslize para navegar · toque no jogo centralizado para abrir · segure para editar</div>
  </div>
</div>
<div id="sheet"><div class="panel">
  <h3 id="sh">Editar jogo</h3>
  <label>Nome</label><input type="text" id="fn" autocomplete="off">
  <div class="seg"><button id="kapp" class="on">App Android</button><button id="kemu">Jogo de emulador</button></div>
  <div id="gapp"><button class="fbtn" id="bap" style="width:100%;margin-top:10px">Escolher app instalado</button><label>Pacote Android (ou link do app)</label><input type="text" id="fp" autocomplete="off" autocapitalize="off" spellcheck="false"></div>
  <div id="gemu" style="display:none"><label>Emulador</label>
  <select id="fe" class="sel"><option value="">Nenhum (abrir o app normal)</option><option value="yuzu">Eden / Yuzu e derivados (Switch)</option><option value="ppsspp">PPSSPP (PSP)</option><option value="nether">NetherSX2 / AetherSX2 (PS2)</option><option value="duck">DuckStation (PS1)</option><option value="custom">Outro emulador</option></select>
  <button class="fbtn" id="be" style="width:100%;margin-top:8px">Escolher emulador instalado</button>
  <input type="text" id="fep" placeholder="Pacote do emulador" autocomplete="off" autocapitalize="off" spellcheck="false" style="margin-top:8px">
  <button class="fbtn" id="br" style="width:100%;margin-top:8px">Escolher disco/jogo</button>
  <select id="fem" class="sel" style="margin-top:8px"><option value="view">Abrir o arquivo no emulador (padrão)</option><option value="tech">Estilo Yuzu/Eden (Switch)</option><option value="exturi">Enviar o endereço do arquivo (NetherSX2/AetherSX2)</option><option value="extra">Enviar o caminho do arquivo (avançado)</option></select>
  <div id="fadv" style="display:none"><input type="text" id="fec" placeholder="Classe da activity do emulador" autocapitalize="off" spellcheck="false"><input type="text" id="fex" placeholder="Nome do extra (ex.: bootPath)" autocapitalize="off" spellcheck="false"></div>
  </div>
  <label>Cor do jogo</label><input type="range" id="fh" min="0" max="360">
  <button class="fbtn" id="bnet" style="width:100%;margin-top:14px">Buscar capas e fundos (Steam + Twitch)</button>
  <div class="small" id="bgst"></div>
  <div class="row2" style="margin-top:10px"><button class="fbtn" id="bc">Escolher capa</button><button class="fbtn" id="bb">Escolher fundo</button></div>
  <label style="display:flex;gap:8px;align-items:center;margin-top:14px"><input type="checkbox" id="ff"> Favorito</label>
  <div class="small">Dica: no Android, o nome do pacote aparece no link da Play Store, depois de id=. As imagens vêm da sua galeria e ficam salvas só neste aparelho.</div>
  <input type="file" id="fc" accept="image/*" hidden><input type="file" id="fg" accept="image/*" hidden>
  <div class="acts"><button class="b-d" id="bd">Excluir</button><button class="b-c" id="bx">Cancelar</button><button class="b-s" id="bs">Salvar</button></div>
</div></div>
<div id="msheet"><div class="panel">
  <h3>Biblioteca</h3>
  <button class="fbtn" id="mi" style="width:100%">Importar apps instalados</button>
  <label>Chave do SteamGridDB (grátis: steamgriddb.com, Preferências, API)</label>
  <input type="text" id="mk" autocomplete="off" autocapitalize="off" spellcheck="false">
  <label>Twitch / IGDB: Client ID e Client Secret (grátis em dev.twitch.tv/console)</label>
  <input type="text" id="mti" placeholder="Client ID" autocomplete="off" autocapitalize="off" spellcheck="false">
  <input type="text" id="mts" placeholder="Client Secret" autocomplete="off" autocapitalize="off" spellcheck="false" style="margin-top:8px">
  <button class="fbtn" id="mc" style="width:100%;margin-top:10px">Buscar capas de todos os jogos sem capa</button>
  <div class="small" id="ms"></div>
  <div class="apps" id="al" style="display:none"></div>
  <div class="acts"><button class="b-c" id="mx">Fechar</button><button class="b-s" id="ma" style="display:none">Adicionar selecionados</button></div>
</div></div>
<div id="lsheet"><div class="panel">
  <h3 id="lt"></h3>
  <input type="text" id="lf" placeholder="Filtrar" autocomplete="off">
  <div class="apps" id="ll" style="max-height:44vh"></div>
  <div class="acts" id="lb"></div>
  <div class="acts"><button class="b-c" id="lx">Fechar</button></div>
</div></div>
<div id="csheet"><div class="panel" style="max-height:94%">
  <h3>Capas e fundos</h3>
  <div class="tabs2"><button id="tc" class="on">Capas</button><button id="tb">Fundos</button></div>
  <div id="bgt" style="display:none">
    <div class="small" style="margin:0 0 6px">Escolha um fundo para cada posição do celular:</div>
    <div class="ori"><button id="op" class="on"><i id="opi"></i><span>Retrato</span><u id="opx">✕</u></button><button id="ol"><i id="oli"></i><span>Paisagem</span><u id="olx">✕</u></button></div>
    <label id="bgpl" style="margin:4px 0 2px"></label><input type="range" id="bgpos" min="0" max="100" value="50">
  </div>
  <div class="row2"><input type="text" id="cq" placeholder="Nome do jogo" autocomplete="off"><button class="b-s" id="cgo" style="flex:0 0 auto;padding:0 18px;border:0;border-radius:8px;font-weight:700;color:#fff;background:var(--ac)">Buscar</button></div>
  <div class="small" id="cs"></div>
  <div class="grid" id="cg"></div>
  <div class="acts"><button class="b-c" id="ccfg">Chaves (☰)</button><button class="b-c" id="cx">Fechar</button></div>
</div></div>
<section class="page" id="pg-ach" aria-hidden="true"><div class="ph"><button class="mbtn" data-menu aria-label="Abrir menu"><svg viewBox="0 0 24 24" aria-hidden="true"><path d="M3 6h18v2H3V6zm0 5h18v2H3v-2zm0 5h18v2H3v-2z"/></svg></button><h1>Achievements</h1></div><div class="pb" id="ach-body"></div></section>
<section class="page" id="pg-set" aria-hidden="true"><div class="ph"><button class="mbtn" data-menu aria-label="Abrir menu"><svg viewBox="0 0 24 24" aria-hidden="true"><path d="M3 6h18v2H3V6zm0 5h18v2H3v-2zm0 5h18v2H3v-2z"/></svg></button><h1>Settings</h1></div><div class="pb" id="set-body"></div></section>
<section class="page" id="pg-game" aria-hidden="true"><div class="ph"><button class="mbtn" id="gback" aria-label="Voltar"><svg viewBox="0 0 24 24" aria-hidden="true"><path d="M20 11H7.83l5.59-5.59L12 4l-8 8 8 8 1.41-1.41L7.83 13H20v-2z"/></svg></button><h1 id="gtitle">Jogo</h1></div><div class="pb" id="gbody"></div></section>
<section class="page" id="pg-hub" aria-hidden="true"><div class="pb" id="hubbody"></div></section>
<div id="hview"><img alt=""></div>
<div id="edge"></div>
<div id="scrim"></div>
<nav id="side" aria-label="Navegação"><div class="sin">
  <button class="stg" id="sidetg" aria-label="Expandir ou recolher o menu"><svg viewBox="0 0 24 24" aria-hidden="true"><path d="M15.41 7.41 14 6l-6 6 6 6 1.41-1.41L10.83 12z"/></svg></button>
  <div class="its">
    <button class="it on" data-p="home" aria-label="Home"><svg viewBox="0 0 24 24" aria-hidden="true"><path d="M10 20v-6h4v6h5v-8h3L12 3 2 12h3v8z"/></svg><span>Home</span></button>
    <button class="it" data-p="achievements" aria-label="Achievements"><svg viewBox="0 0 24 24" aria-hidden="true"><path d="M19 5h-2V3H7v2H5c-1.1 0-2 .9-2 2v1c0 2.55 1.92 4.63 4.39 4.94.63 1.5 1.98 2.63 3.61 2.96V19H7v2h10v-2h-4v-3.1c1.63-.33 2.98-1.46 3.61-2.96C19.08 12.63 21 10.55 21 8V7c0-1.1-.9-2-2-2zM5 8V7h2v3.82C5.84 10.4 5 9.3 5 8zm14 0c0 1.3-.84 2.4-2 2.82V7h2v1z"/></svg><span>Achievements</span></button>
    <button class="it" data-p="settings" aria-label="Settings"><svg viewBox="0 0 24 24" aria-hidden="true"><path d="M19.14 12.94c.04-.3.06-.61.06-.94 0-.32-.02-.64-.07-.94l2.03-1.58c.18-.14.23-.41.12-.61l-1.92-3.32c-.12-.22-.37-.29-.59-.22l-2.39.96c-.5-.38-1.03-.7-1.62-.94l-.36-2.54c-.04-.24-.24-.41-.48-.41h-3.84c-.24 0-.43.17-.47.41l-.36 2.54c-.59.24-1.13.57-1.62.94l-2.39-.96c-.22-.08-.47 0-.59.22L2.74 8.87c-.12.21-.08.47.12.61l2.03 1.58c-.05.3-.09.63-.09.94s.02.64.07.94l-2.03 1.58c-.18.14-.23.41-.12.61l1.92 3.32c.12.22.37.29.59.22l2.39-.96c.5.38 1.03.7 1.62.94l.36 2.54c.05.24.24.41.48.41h3.84c.24 0 .44-.17.47-.41l.36-2.54c.59-.24 1.13-.56 1.62-.94l2.39.96c.22.08.47 0 .59-.22l1.92-3.32c.12-.22.07-.47-.12-.61l-2.01-1.58zM12 15.6c-1.98 0-3.6-1.62-3.6-3.6s1.62-3.6 3.6-3.6 3.6 1.62 3.6 3.6-1.62 3.6-3.6 3.6z"/></svg><span>Settings</span></button>
  </div>
</div></nav>
<div id="asheet"><div class="panel">
  <h3>Nova conquista personalizada</h3>
  <label>Nome</label><input type="text" id="fa_name" maxlength="60" autocomplete="off">
  <label>Descrição</label><input type="text" id="fa_desc" maxlength="140" autocomplete="off">
  <label>Pontuação (opcional)</label><input type="number" id="fa_pts" min="0" max="10000" inputmode="numeric">
  <label style="display:flex;gap:8px;align-items:center;margin-top:14px"><input type="checkbox" id="fa_sec"> Conquista secreta (a descrição só aparece ao desbloquear)</label>
  <div class="small">Conquistas personalizadas são criadas por você, ficam só neste aparelho e não são oficiais.</div>
  <div class="acts"><button class="b-c" id="fa_cancel">Cancelar</button><button class="b-s" id="fa_save">Criar</button></div>
</div></div>
<div id="rsheet"><div class="panel">
  <h3>Identificar no RetroAchievements</h3>
  <div class="small" id="rs_info"></div>
  <label>Nome do jogo</label><input type="text" id="rs_q" autocomplete="off">
  <label>Console</label><select id="rs_c" class="sel2" style="width:100%;max-width:100%"></select>
  <button class="bt" id="rs_go" style="width:100%">Buscar</button>
  <div class="apps" id="rs_list"></div>
  <div class="acts"><button class="b-c" id="rs_x">Fechar</button></div>
</div></div>
<div id="vsheet"><div class="panel" style="max-height:94%">
  <h3>Visual do jogo</h3>
  <div class="tabs2"><button data-vk="hero" class="on">Fundo</button><button data-vk="logo">Logo</button><button data-vk="icon">Ícone</button><button data-vk="game">Jogo</button></div>
  <div class="row2"><input type="text" id="vq" placeholder="Nome do jogo" autocomplete="off"><button class="b-s" id="vgo" style="flex:0 0 auto;padding:0 18px;border:0;border-radius:8px;font-weight:700;color:#fff;background:var(--ac)">Buscar</button></div>
  <div class="small" id="vst"></div>
  <div class="grid hw" id="vg"></div>
  <div class="acts"><button class="b-c" id="vclr">Remover</button><button class="b-c" id="vx">Fechar</button></div>
</div></div>
<div id="toast"></div>
<script>
(function(){
var $=function(s){return document.querySelector(s)};
var games=load(),tab='rec',sel=null,editing=null,tmp={},hue=205,layer=0;
function seed(){return [["Exemplo: Ação",205],["Exemplo: Aventura",150],["Exemplo: Corrida",30],["Exemplo: Puzzle",290],["Exemplo: RPG",350]].map(function(a,i){return{id:"g"+i,name:a[0],pkg:"",hue:a[1],cover:"",bg:"",fav:i<2,last:0,plays:0}})}
function load(){try{var v=JSON.parse(localStorage.getItem("bp_games"));if(Array.isArray(v)&&v.length)return v}catch(e){}var dg=(window.DB&&DB.available)?DB.loadGames():[];if(dg.length)return dg;return window.Native?[]:seed()}
function save(){try{localStorage.setItem("bp_games",JSON.stringify(games))}catch(e){toast("Sem espaço para salvar a imagem")}if(window.DB)DB.syncGames(games)}
function toast(m){var t=$("#toast");t.textContent=String(m).slice(0,140);t.classList.add("on");clearTimeout(toast.h);toast.h=setTimeout(function(){t.classList.remove("on")},3200)}
function list(){var l=games.slice();if(tab==="rec")l.sort(function(a,b){return(b.last||0)-(a.last||0)});else if(tab==="fav")l=l.filter(function(g){return g.fav});else l.sort(function(a,b){return a.name.localeCompare(b.name)});return l}
function grad(h){return"linear-gradient(160deg,hsl("+h+" 70% 48%),hsl("+((h+50)%360)+" 60% 14%))"}
function render(){
  var row=$("#row");row.innerHTML="";var l=list();
  l.forEach(function(g){
    var c=document.createElement("div");c.className="card";c.dataset.id=g.id;
    if(g.cover){var ci=document.createElement("img");ci.className="cv";ci.decoding="async";ci.alt="";ci.draggable=false;ci.src=g.cover;ci.onload=function(){var r=ci.naturalWidth/ci.naturalHeight;if(r>0.8||r<0.55){c.classList.add("fit");c.style.setProperty("--fi","url(\""+g.cover+"\")")}};c.appendChild(ci)}else{c.style.background=grad(g.hue);var s=document.createElement("span");s.className="ini";s.textContent=(g.name.replace(/^Exemplo:\s*/,"")[0]||"?").toUpperCase();if(g.icon){s.textContent="";var im=document.createElement("img");im.src=g.icon;im.className="ico";s.appendChild(im)}c.appendChild(s)}
    if(!g.cover){var n=document.createElement("div");n.className="nm";n.textContent=g.name;c.appendChild(n)}
    row.appendChild(c)});
  var a=document.createElement("div");a.className="card add";a.dataset.id="__add";a.textContent="+";row.appendChild(a);
  $("#sect").textContent={rec:"Jogos recentes",fav:"Favoritos",all:"Todos os jogos"}[tab];
  if(!l.length){sel=null;$("#tt").textContent="Nada aqui ainda";$("#mt").textContent="Toque em ☰ para importar seus apps";return}
  if(!sel||!l.some(function(g){return g.id===sel}))sel=l[0].id;
  pick(sel,true,true)}
function find(id){return games.filter(function(g){return g.id===id})[0]}
function pick(id,scroll,instant){
  if(id==="__add")return;sel=id;var g=find(id);if(!g)return;
  [].forEach.call(document.querySelectorAll(".card"),function(c){c.classList.toggle("sel",c.dataset.id===id)});
  $("#tt").textContent=g.name;
  $("#mt").textContent=g.plays?("▶ "+g.plays+(g.plays>1?" aberturas":" abertura")+" · último acesso "+ago(g.last)):"▶ Ainda não aberto";
  setBg(g);hue=g.hue;if(!window.bpAccent)document.documentElement.style.setProperty("--ac","hsl("+g.hue+" 85% 60%)");
  if(scroll){var el=document.querySelector('.card[data-id="'+id+'"]');if(el){suppress=true;el.scrollIntoView({behavior:instant?"auto":"smooth",inline:"center",block:"nearest"});setTimeout(function(){suppress=false},instant?60:320)}}}
function ago(t){var m=Math.round((Date.now()-t)/60000);if(m<1)return"agora";if(m<60)return"há "+m+" min";var h=Math.round(m/60);if(h<24)return"há "+h+" h";return"há "+Math.round(h/24)+" d"}
function bgFor(g){var l=matchMedia("(orientation:landscape)").matches;return(l?g.bgL:g.bgP)||g.bg||g.bgL||g.bgP||""}
function setBg(g){layer^=1;var n=$("#b"+layer),o=$("#b"+(layer^1)),bx=bgFor(g),im=bx||g.cover,land=matchMedia("(orientation:landscape)").matches;
  n.style.backgroundImage=im?'url("'+im+'")':grad(g.hue);n.style.backgroundPosition=bx?(land?"center "+(g.bgLy==null?50:g.bgLy)+"%":(g.bgPx==null?50:g.bgPx)+"% center"):"center";n.style.filter=im&&!bx?"blur(18px) saturate(1.3) brightness(.8)":"saturate(1.15)";
  n.classList.remove("on");void n.offsetWidth;n.classList.add("on");o.classList.remove("on")}
var suppress=false,st;
$("#row").addEventListener("scroll",function(){if(suppress)return;clearTimeout(st);st=setTimeout(function(){var r=$("#row"),mid=r.getBoundingClientRect().left+r.clientWidth/2,best=null,bd=1e9;
  [].forEach.call(r.children,function(c){var b=c.getBoundingClientRect(),d=Math.abs(b.left+b.width/2-mid);if(d<bd){bd=d;best=c}});
  if(best&&best.dataset.id!==sel&&best.dataset.id!=="__add")pick(best.dataset.id,false)},30)},{passive:true});
var lp=null,lpFired=false,sx=0;
$("#row").addEventListener("pointerdown",function(e){var c=e.target.closest(".card");if(!c)return;lpFired=false;sx=e.clientX;
  lp=setTimeout(function(){lpFired=true;if(navigator.vibrate)navigator.vibrate(20);if(c.dataset.id!=="__add")openEdit(c.dataset.id)},550)});
["pointerup","pointercancel"].forEach(function(n){$("#row").addEventListener(n,function(){clearTimeout(lp)})});
$("#row").addEventListener("pointermove",function(e){if(Math.abs(e.clientX-sx)>8)clearTimeout(lp)});
$("#row").addEventListener("click",function(e){var c=e.target.closest(".card");if(!c||lpFired)return;
  if(c.dataset.id==="__add")return openEdit(null);
  if(c.dataset.id===sel)launch();else pick(c.dataset.id,true)});
$("#pl").onclick=launch;$("#cfg").onclick=function(){openEdit(null)};
$("#tabs").addEventListener("click",function(e){var b=e.target.closest("button");if(!b)return;tab=b.dataset.t;[].forEach.call($("#tabs").children,function(x){x.classList.toggle("on",x===b)});sel=null;render()});
function launch(){var g=find(sel);if(!g)return;var c=document.querySelector('.card[data-id="'+g.id+'"]');
  var em=g.emu&&g.emu.pkg&&g.rom&&g.rom.uri;if(!g.pkg&&!em){toast("Abra o editor e informe o pacote ou o emulador");return}
  if(c)c.classList.add("go");g.last=Date.now();g.plays=(g.plays||0)+1;save();toast("Abrindo "+g.name+"…");
  var p=(g.pkg||"").trim();
  setTimeout(function(){if(c)c.classList.remove("go");if(window.Native){if(em){var md=g.emu.mode||"view";if(md==="view"&&/eden|yuzu|citron|suyu|sudachi|torzu|kenji/i.test(g.emu.pkg))md="tech";if(md==="extra"&&/aethersx2/i.test(g.emu.pkg))md="exturi";var rr=Native.launchEmu(g.emu.pkg,md,g.rom.uri,g.rom.path||"",g.emu.comp||"",g.emu.extra||"");if(rr!=="ok")toast("Emulador: "+rr)}else if(!Native.launch(p))toast("App não encontrado");render();return}
    if(/^[a-z][a-z0-9+.-]*:\/\//i.test(p))location.href=p;
    else location.href="intent:#Intent;action=android.intent.action.MAIN;category=android.intent.category.LAUNCHER;package="+p+";end";
    render()},280)}
function openEdit(id){editing=id;tmp={};var g=id?find(id):{name:"",pkg:"",hue:Math.floor(Math.random()*360),fav:false,cover:"",bg:""};
  $("#sh").textContent=id?"Editar jogo":"Novo jogo";$("#fn").value=g.name;$("#fp").value=g.pkg;$("#fh").value=g.hue;$("#ff").checked=!!g.fav;
  $("#bc").classList.toggle("ok",!!g.cover);$("#bb").classList.toggle("ok",!!g.bg);
  $("#bc").textContent=g.cover?"Capa definida ✓":"Escolher capa";$("#bb").textContent=g.bg?"Fundo definido ✓":"Escolher fundo";
  fillEmu(g);tmp.bgL=g.bgL||"";tmp.bgP=g.bgP||"";tmp.bgPx=g.bgPx==null?50:g.bgPx;tmp.bgLy=g.bgLy==null?50:g.bgLy;updBgSt();$("#bd").style.display=id?"":"none";$("#sheet").classList.add("open")}
function closeEdit(){$("#sheet").classList.remove("open")}
$("#bx").onclick=closeEdit;$("#sheet").addEventListener("click",function(e){if(e.target.id==="sheet")closeEdit()});
$("#bc").onclick=function(){$("#fc").click()};$("#bb").onclick=function(){$("#fg").click()};
function shrink(file,mw,mh,cb){var r=new FileReader();r.onload=function(){var im=new Image();im.onload=function(){var k=Math.min(1,mw/im.width,mh/im.height),c=document.createElement("canvas");c.width=Math.round(im.width*k);c.height=Math.round(im.height*k);c.getContext("2d").drawImage(im,0,0,c.width,c.height);cb(c.toDataURL("image/jpeg",.8))};im.src=r.result};r.readAsDataURL(file)}
$("#fc").onchange=function(){var f=this.files[0];if(f)shrink(f,520,780,function(d){tmp.cover=d;$("#bc").textContent="Capa pronta ✓";$("#bc").classList.add("ok")})};
$("#fg").onchange=function(){var f=this.files[0];if(f)shrink(f,1500,1500,function(d){tmp.bg=d;$("#bb").textContent="Fundo pronto ✓";$("#bb").classList.add("ok")})};
$("#bs").onclick=function(){var n=$("#fn").value.trim();if(!n){toast("Dê um nome ao jogo");return}if(ek==="emu"&&(!$("#fep").value.trim()||!tmp.rom)){toast("Escolha o emulador e o disco do jogo");return}
  var g=editing?find(editing):{id:"g"+Date.now(),plays:0,last:0,cover:"",bg:""};
  g.name=n;g.pkg=$("#fp").value.trim();g.hue=+$("#fh").value;g.fav=$("#ff").checked;
  if(tmp.cover)g.cover=tmp.cover;if(tmp.bg)g.bg=tmp.bg;g.bgL=tmp.bgL||"";g.bgP=tmp.bgP||"";g.bgPx=tmp.bgPx;g.bgLy=tmp.bgLy;readEmu(g);
  if(!editing)games.push(g);save();sel=g.id;closeEdit();render()};
$("#bd").onclick=function(){if(!confirm("Excluir este jogo da biblioteca?"))return;games=games.filter(function(g){return g.id!==editing});save();sel=null;closeEdit();render()};
document.addEventListener("keydown",function(e){var l=list(),i=l.map(function(g){return g.id}).indexOf(sel);
  if(e.key==="ArrowRight"&&i<l.length-1)pick(l[i+1].id,true);else if(e.key==="ArrowLeft"&&i>0)pick(l[i-1].id,true);else if(e.key==="Enter")launch()});
function tick(){var d=new Date();$("#clock").textContent=("0"+d.getHours()).slice(-2)+":"+("0"+d.getMinutes()).slice(-2)}
tick();setInterval(tick,15000);
try{if(navigator.getBattery)navigator.getBattery().then(function(b){function u(){$("#bl").style.width=Math.round(b.level*100)+"%"}u();b.addEventListener("levelchange",u)})}catch(e){}
var cv=$("#fx"),cx=cv.getContext("2d"),P=[],W,H;
function rs(){var r=window.devicePixelRatio||1;W=cv.width=innerWidth*r;H=cv.height=innerHeight*r}
rs();addEventListener("resize",rs);
for(var i=0;i<46;i++)P.push({x:Math.random(),y:Math.random(),r:Math.random()*2.2+.6,v:Math.random()*.00035+.00008,s:Math.random()*.0002-.0001,a:Math.random()*.5+.2,p:Math.random()*6});
var rm=matchMedia("(prefers-color-scheme: dark)")&&matchMedia("(prefers-reduced-motion: reduce)").matches;
function frame(t){if((window.bpPage&&window.bpPage!=="home")||window.bpFx===false){if(window.bpFx===false)cx.clearRect(0,0,W,H);if(!rm)requestAnimationFrame(frame);return}cx.clearRect(0,0,W,H);
  P.forEach(function(q){q.y-=q.v*16;q.x+=q.s*16+Math.sin(t/2000+q.p)*.0003;if(q.y<-.02){q.y=1.02;q.x=Math.random()}
    cx.globalAlpha=q.a*(.6+.4*Math.sin(t/900+q.p));cx.fillStyle="hsl("+hue+",90%,72%)";cx.shadowColor="hsl("+hue+",90%,60%)";cx.shadowBlur=10;
    cx.beginPath();cx.arc(q.x*W,q.y*H,q.r*(window.devicePixelRatio||1),0,6.283);cx.fill()});
  if(!rm)requestAnimationFrame(frame)}
requestAnimationFrame(frame);
var isApp=!!window.Native,found=[],q=[],tot=0,okc=0;
function hash(s){var h=0;for(var i=0;i<s.length;i++)h=(h*31+s.charCodeAt(i))|0;return h}
function sm(o){$("#msheet").classList.toggle("open",o)}
$("#mn").onclick=function(){$("#mk").value=localStorage.getItem("bp_key")||"";$("#mti").value=localStorage.getItem("bp_tid")||"";$("#mts").value=localStorage.getItem("bp_tsec")||"";sm(true)};
$("#mx").onclick=function(){sm(false)};
$("#msheet").addEventListener("click",function(e){if(e.target.id==="msheet")sm(false)});
$("#mi").onclick=function(){if(!isApp){$("#ms").textContent="Disponível só no app Android.";return}
  try{found=JSON.parse(Native.apps())}catch(e){$("#ms").textContent="Não foi possível ler os apps.";return}
  var have={};games.forEach(function(g){have[g.pkg]=1});
  found=found.filter(function(a){return!have[a.pkg]}).sort(function(a,b){return a.name.localeCompare(b.name)});
  var al=$("#al");al.innerHTML="";al.style.display="block";
  found.forEach(function(a,i){var r=document.createElement("label");r.className="ap";r.innerHTML='<input type="checkbox" data-i="'+i+'"><img alt=""><span></span>';r.querySelector("img").src=a.icon;r.querySelector("span").textContent=a.name;al.appendChild(r)});
  $("#ma").style.display="";$("#ms").textContent=found.length+" apps encontrados. Marque os jogos."};
$("#ma").onclick=function(){var n=0;games=games.filter(function(g){return g.pkg||!/^Exemplo/.test(g.name)});
  [].forEach.call($("#al").querySelectorAll("input:checked"),function(c,k){var a=found[+c.dataset.i];games.push({id:"g"+Date.now()+"_"+k,name:a.name,pkg:a.pkg,icon:a.icon,hue:Math.abs(hash(a.pkg))%360,cover:"",bg:"",fav:false,last:0,plays:0});n++});
  save();$("#al").style.display="none";$("#ma").style.display="none";$("#ms").textContent=n+" jogos adicionados. Agora busque as capas.";sel=null;render()};
$("#mc").onclick=function(){var k=$("#mk").value.trim();if(!isApp){$("#ms").textContent="Disponível só no app Android.";return}
  var ti=$("#mti").value.trim(),ts=$("#mts").value.trim();if(!k&&!(ti&&ts)){$("#ms").textContent="Cole a chave da Steam ou o Client ID e Secret da Twitch.";return}
  localStorage.setItem("bp_key",k);localStorage.setItem("bp_tid",ti);localStorage.setItem("bp_tsec",ts);q=games.filter(function(g){return!g.cover&&g.pkg}).map(function(g){return g.id});tot=q.length;okc=0;
  if(!q.length){$("#ms").textContent="Todos os jogos já têm capa.";return}nx()};
function nx(){if(!q.length){$("#ms").textContent="Concluído: "+okc+" de "+tot+" capas.";save();sel=null;render();return}
  var g=find(q[0]);$("#ms").textContent="Buscando "+g.name+" ("+(tot-q.length+1)+"/"+tot+")…";Native.cover(g.id,g.name,localStorage.getItem("bp_key")||"",localStorage.getItem("bp_tid")||"",localStorage.getItem("bp_tsec")||"")}
window.onCover=function(id,c,err){var g=find(id);if(g&&c){g.cover=c;okc++}q.shift();save();
  if(err&&/chave|credenciais/.test(err)){q=[];$("#ms").textContent="Credenciais inválidas.";return}nx()};
var PRE={yuzu:{pkg:"dev.eden.eden_emulator",mode:"tech",comp:"",extra:""},ppsspp:{pkg:"org.ppsspp.ppsspp",mode:"view",comp:"",extra:""},nether:{pkg:"xyz.aethersx2.android",mode:"exturi",comp:"xyz.aethersx2.android.EmulationActivity",extra:"bootPath"},duck:{pkg:"com.github.stenzek.duckstation",mode:"extra",comp:"com.github.stenzek.duckstation.EmulationActivity",extra:"bootPath"}};
function showAdv(){$("#fadv").style.display=["extra","exturi"].indexOf($("#fem").value)>-1?"block":"none"}
function fillEmu(g){var e=g.emu||{};$("#fe").value=e.preset||"";$("#fep").value=e.pkg||"";$("#fem").value=e.mode||"view";$("#fec").value=e.comp||"";$("#fex").value=e.extra||"";tmp.rom=g.rom||null;setKind(e.pkg?"emu":"app");$("#br").textContent=g.rom?"Jogo: "+g.rom.name+" ✓":"Escolher disco/jogo";showAdv()}
$("#fe").onchange=function(){var p=PRE[this.value];if(p){$("#fep").value=p.pkg;$("#fem").value=p.mode;$("#fec").value=p.comp;$("#fex").value=p.extra}showAdv()};
$("#fem").onchange=showAdv;
function openList(title,items,pick,btns){
  $("#lt").textContent=title;$("#lf").value="";
  var bx=$("#lb");bx.innerHTML="";
  (btns||[]).forEach(function(b){var e=document.createElement("button");e.className="b-c";e.textContent=b.t;e.onclick=b.f;bx.appendChild(e)});
  function draw(){var f=$("#lf").value.toLowerCase(),l=$("#ll");l.innerHTML="";
    var sh=items.filter(function(i){return i.n.toLowerCase().indexOf(f)>-1});
    if(!sh.length){l.innerHTML='<div class="small">Nada encontrado.</div>';return}
    sh.slice(0,300).forEach(function(i){var r=document.createElement("div");r.className="ap";
      if(i.i){var im=document.createElement("img");im.alt="";im.src=i.i;r.appendChild(im)}
      var s=document.createElement("span");s.textContent=i.n;r.appendChild(s);
      r.onclick=function(){$("#lsheet").classList.remove("open");pick(i)};l.appendChild(r)})}
  $("#lf").oninput=draw;draw();$("#lsheet").classList.add("open")}
$("#lx").onclick=function(){$("#lsheet").classList.remove("open")};
$("#be").onclick=function(){if(!isApp){toast("Disponível só no app Android");return}
  var a;try{a=JSON.parse(Native.apps())}catch(e){toast("Não foi possível ler os apps");return}
  a.sort(function(x,y){return x.name.localeCompare(y.name)});
  openList("Escolha o emulador",a.map(function(x){return{n:x.name,p:x.pkg,i:x.icon}}),function(i){
    var k="custom";for(var p in PRE)if(PRE[p].pkg===i.p)k=p;
    if(k==="custom"&&/eden|yuzu|citron|suyu|sudachi|torzu|kenji/i.test(i.p))k="yuzu";
    $("#fe").value=k;$("#fep").value=i.p;if(PRE[k]){$("#fem").value=PRE[k].mode;$("#fec").value=PRE[k].comp;$("#fex").value=PRE[k].extra}showAdv()})};
function setRom(r){tmp.rom=r;$("#br").textContent="Jogo: "+r.name+" ✓"}
$("#br").onclick=function(){if(!isApp){toast("Disponível só no app Android");return}
  var fn=Native.folderName();if(!fn){Native.pickFolder();return}
  var r;try{r=JSON.parse(Native.listRoms())}catch(e){r=[]}
  r.sort(function(a,b){return a.name.localeCompare(b.name)});
  openList("Pasta: "+fn,r.map(function(x){return{n:x.name,u:x.uri,p:x.path}}),function(i){setRom({uri:i.u,path:i.p,name:i.n})},
    [{t:"Trocar pasta",f:function(){$("#lsheet").classList.remove("open");Native.pickFolder()}},{t:"Arquivo avulso",f:function(){$("#lsheet").classList.remove("open");Native.pickRom()}}])};
window.onFolder=function(){toast("Pasta salva");if(window.bpFolderCtx==="settings"){window.bpFolderCtx="";document.dispatchEvent(new Event("folderchange"));return}$("#br").click()};
function step(d){var l=list(),i=l.map(function(g){return g.id}).indexOf(sel),j=i+d;if(i<0||j<0||j>=l.length)return;pick(l[j].id,true)}
$("#bprev").onclick=function(){step(-1)};$("#bnext").onclick=function(){step(1)};
window.onRom=function(uri,path,name){tmp.rom={uri:uri,path:path,name:name};$("#br").textContent="Jogo: "+name+" ✓"};
function readEmu(g){if(ek==="emu"){var pk=$("#fep").value.trim();g.emu=pk?{preset:$("#fe").value,pkg:pk,mode:$("#fem").value,comp:$("#fec").value.trim(),extra:$("#fex").value.trim()}:null;g.rom=pk?(tmp.rom||null):null;g.pkg=""}else{g.emu=null;g.rom=null}}
var ek="app",sid=0,pend=0,tot2=0,errs=[],ckind="cover",lastEl=null;
function setKind(k){ek=k;$("#gapp").style.display=k==="app"?"block":"none";$("#gemu").style.display=k==="emu"?"block":"none";$("#kapp").classList.toggle("on",k==="app");$("#kemu").classList.toggle("on",k==="emu")}
$("#kapp").onclick=function(){setKind("app")};$("#kemu").onclick=function(){setKind("emu")};
$("#bap").onclick=function(){if(!isApp){toast("Disponível só no app Android");return}
  var a;try{a=JSON.parse(Native.apps())}catch(e){toast("Não foi possível ler os apps");return}
  a.sort(function(x,y){return x.name.localeCompare(y.name)});
  openList("Escolha o app",a.map(function(x){return{n:x.name,p:x.pkg,i:x.icon}}),function(i){$("#fp").value=i.p;if(!$("#fn").value.trim())$("#fn").value=i.n})};
function setTab(k){ckind=k;$("#tc").classList.toggle("on",k==="cover");$("#tb").classList.toggle("on",k==="bg");$("#cg").className="grid"+(k==="bg"&&bgo==="l"?" gbg":"");$("#bgt").style.display=k==="bg"?"block":"none";if(k==="bg")updBgSt()}
function runSearch(){
  var sg=localStorage.getItem("bp_key")||"",ti=localStorage.getItem("bp_tid")||"",ts=localStorage.getItem("bp_tsec")||"",hasT=!!(ti&&ts);
  if(!sg&&!hasT){$("#cs").textContent="Configure a chave da Steam ou a da Twitch no menu ☰.";return}
  var nm=$("#cq").value.trim();if(!nm){$("#cs").textContent="Digite o nome do jogo.";return}
  sid++;pend=(sg?1:0)+(hasT?1:0);tot2=0;errs=[];$("#cg").innerHTML="";$("#cs").textContent="Buscando nas duas fontes…";
  Native.search(sid,skind(),nm,sg,ti,ts)}
window.onResults=function(id,k,src,items,err){if(id!==sid)return;pend--;
  items.forEach(function(it){var d=document.createElement("div");d.className="gi";
    var im=document.createElement("img");im.loading="lazy";im.alt="";im.src=it.t;
    var b=document.createElement("span");b.textContent=src==="SteamGridDB"?"Steam":"Twitch";
    d.appendChild(im);d.appendChild(b);
    d.onclick=function(){lastEl=d;d.classList.add("busy");$("#cs").textContent="Baixando imagem…";pendO=bgo;Native.pickImage(k,it.u)};
    $("#cg").appendChild(d)});
  tot2+=items.length;if(err)errs.push(src+": "+err);
  var e=errs.length?" ("+errs.join("; ")+")":"";
  $("#cs").textContent=pend>0?"Buscando… "+tot2+" imagens":(tot2?tot2+" imagens. Toque para escolher."+e:"Nada encontrado"+(e||"."))};
window.onPicked=function(k,url,err){if(lastEl)lastEl.classList.remove("busy");
  if(err||!url){$("#cs").textContent="Falhou: "+(err||"imagem inválida");return}
  if(k==="cover"){tmp.cover=url;$("#bc").textContent="Capa pronta \u2713";$("#bc").classList.add("ok")}else{if(pendO==="p")tmp.bgP=url;else tmp.bgL=url;updBgSt()}
  [].forEach.call($("#cg").children,function(x){x.classList.remove("chosen")});if(lastEl)lastEl.classList.add("chosen");
  $("#cs").textContent=(k==="cover"?"Capa":(pendO==="p"?"Fundo de retrato":"Fundo de paisagem"))+" escolhido. Troque de aba ou toque em Fechar."};
$("#bnet").onclick=function(){var nm=$("#fn").value.trim();if(!isApp){toast("Disponível só no app Android");return}
  if(!nm){toast("Digite o nome do jogo primeiro");return}
  bgo=matchMedia("(orientation:landscape)").matches?"l":"p";$("#cq").value=nm;setTab("cover");$("#csheet").classList.add("open");runSearch()};
$("#tc").onclick=function(){setTab("cover");runSearch()};$("#tb").onclick=function(){setTab("bg");runSearch()};
$("#cgo").onclick=runSearch;$("#cx").onclick=function(){$("#csheet").classList.remove("open")};
$("#ccfg").onclick=function(){$("#csheet").classList.remove("open");$("#mn").click()};
window.bpSel=function(){return sel};window.bpLaunch=function(id){if(id)sel=id;launch()};
window.bpRefreshAccent=function(){var g=find(sel);if(g)document.documentElement.style.setProperty("--ac","hsl("+g.hue+" 85% 60%)")};
var bgo="p",pendO="p";
function skind(){return ckind==="cover"?"cover":(bgo==="p"?"bgp":"bg")}
function updBgSt(){
  var p=tmp.bgP||"",l=tmp.bgL||"",px=tmp.bgPx==null?50:tmp.bgPx,ly=tmp.bgLy==null?50:tmp.bgLy;
  $("#opi").style.backgroundImage=p?'url("'+p+'")':"none";$("#oli").style.backgroundImage=l?'url("'+l+'")':"none";
  $("#opi").style.backgroundPosition=px+"% center";$("#oli").style.backgroundPosition="center "+ly+"%";
  $("#op").classList.toggle("on",bgo==="p");$("#ol").classList.toggle("on",bgo==="l");
  $("#opx").style.display=p?"inline":"none";$("#olx").style.display=l?"inline":"none";
  $("#bgpos").value=bgo==="p"?px:ly;
  $("#bgpl").textContent=bgo==="p"?"Posição horizontal da imagem no retrato":"Posição vertical da imagem na paisagem";
  var st=$("#bgst");if(st)st.textContent="Fundos: retrato "+(p?"\u2713":"\u2014")+" \u00b7 paisagem "+(l?"\u2713":"\u2014")}
function pickO(o){bgo=o;updBgSt();$("#cg").className="grid"+(ckind==="bg"&&o==="l"?" gbg":"");if(ckind==="bg")runSearch()}
$("#op").onclick=function(){pickO("p")};$("#ol").onclick=function(){pickO("l")};
$("#opx").onclick=function(e){e.stopPropagation();tmp.bgP="";updBgSt()};
$("#olx").onclick=function(e){e.stopPropagation();tmp.bgL="";updBgSt()};
$("#bgpos").oninput=function(){var v=+this.value;if(bgo==="p")tmp.bgPx=v;else tmp.bgLy=v;updBgSt()};
try{matchMedia("(orientation:landscape)").addEventListener("change",function(){var g=find(sel);if(g)setBg(g)})}catch(e){}
if(isApp&&!games.length)setTimeout(function(){$("#mn").click()},400);
render();
})();
</script>
<script src="js/achievements.js"></script>
<script src="js/settings.js"></script>
<script src="js/retro.js"></script>
<script src="js/gamehub.js"></script>
<script src="js/xbox.js"></script>
<script src="js/localreader.js"></script>
<script src="js/nav.js"></script>
</body>
</html>
EOF_FILE
cat > app/src/main/assets/css/nav.css <<'EOF_FILE'
/* Navegação lateral, páginas e Settings (Etapa 1) */
.logo b{letter-spacing:3px;font-size:16px;font-weight:800;color:var(--tx)}
.logo small{margin-left:8px;font-size:10px;font-weight:700;letter-spacing:.5px;color:var(--mu)}
.ori{display:flex;gap:8px;margin:6px 0 10px}
.ori button{flex:1;display:flex;align-items:center;gap:8px;padding:8px;border-radius:10px;border:2px solid #2b3a4e;background:#0d141d;color:var(--tx);font-weight:700;font-size:13px;text-align:left}
.ori button.on{border-color:var(--ac)}
.ori i{display:block;flex:none;background:#1a2535 center/cover no-repeat;border-radius:4px}
#opi{width:22px;height:38px}
#oli{width:56px;height:32px}
.ori span{flex:1}
.ori u{text-decoration:none;color:var(--mu);padding:4px 8px}
.mbtn{width:40px;height:40px;border:0;border-radius:12px;background:rgba(255,255,255,.12);color:#fff;display:grid;place-items:center;flex:none;-webkit-backdrop-filter:blur(6px);backdrop-filter:blur(6px);transition:transform .12s,background .2s}
.mbtn svg{width:22px;height:22px;fill:currentColor}
.mbtn:active{transform:scale(.92);background:rgba(255,255,255,.22)}
#mn{display:none}
.top{padding-left:calc(18px + env(safe-area-inset-left,0px))}
.nav.l{left:calc(34px + env(safe-area-inset-left,0px))}
#app{transition:visibility 0s}
body.onpage #app,body.onpage #fx{visibility:hidden;transition:visibility 0s linear .28s}

#edge{position:fixed;left:0;top:0;bottom:0;width:calc(28px + env(safe-area-inset-left,0px));z-index:9;touch-action:none}
#scrim{position:fixed;inset:0;background:#000;opacity:0;pointer-events:none;z-index:29;touch-action:none}
#side{position:fixed;top:0;bottom:0;left:env(safe-area-inset-left,0px);width:0;overflow:hidden;visibility:hidden;z-index:30;background:linear-gradient(180deg,rgba(20,29,44,.97),rgba(10,15,24,.97));border-radius:0 24px 24px 0;box-shadow:6px 0 30px rgba(0,0,0,.45);touch-action:none;-webkit-backdrop-filter:blur(16px);backdrop-filter:blur(16px)}
.sin{width:244px;height:100%;padding:calc(14px + env(safe-area-inset-top,0px)) 0 calc(14px + env(safe-area-inset-bottom,0px)) 16px;display:flex;flex-direction:column}
.stg{width:36px;height:36px;margin-left:4px;border:0;border-radius:50%;background:rgba(255,255,255,.08);color:#cfd9e6;display:grid;place-items:center;flex:none}
.stg svg{width:22px;height:22px;fill:currentColor;transform:rotate(180deg);transition:transform .2s}
#side.exp .stg svg{transform:none}
.its{flex:1;display:flex;flex-direction:column;justify-content:center;gap:14px}
.it{width:var(--iw,0px);height:44px;flex:none;border:0;border-radius:22px;background:rgba(255,255,255,.1);color:#e8eef5;display:flex;align-items:center;padding:0;overflow:hidden;transition:background .2s,color .2s,height .26s cubic-bezier(.2,.8,.2,1),border-radius .26s,transform .12s}
.it:active{transform:scale(.97)}
.it svg{flex:none;width:24px;height:24px;margin-left:10px;fill:currentColor;transition:transform .26s cubic-bezier(.2,.8,.2,1)}
.it span{margin-left:14px;font-weight:700;font-size:15px;white-space:nowrap;opacity:var(--lab,0)}
.it.on{background:var(--ac);color:#06121c;height:54px;border-radius:27px;width:calc(var(--iw,0px) + var(--ex,0px));margin-left:calc(var(--ex,0px) / -2)}
.it.on svg{transform:scale(1.15);margin-left:calc(10px + var(--ex,0px) / 2)}
.it.on span{font-size:16px}

.page{position:fixed;inset:0;z-index:8;display:flex;flex-direction:column;background:radial-gradient(120% 80% at 85% 0%,rgba(46,70,120,.35),transparent 60%),#0b1118;transform:translateX(28px);opacity:0;visibility:hidden;overflow:hidden;padding:env(safe-area-inset-top,0px) env(safe-area-inset-right,0px) env(safe-area-inset-bottom,0px) env(safe-area-inset-left,0px);transition:transform .28s cubic-bezier(.2,.8,.2,1),opacity .28s,visibility 0s linear .28s}
.page.show{transform:none;opacity:1;visibility:visible;transition:transform .28s cubic-bezier(.2,.8,.2,1),opacity .28s,visibility 0s}
.ph{display:flex;align-items:center;gap:14px;padding:12px 18px}
.ph h1{margin:0;font-size:20px}
.pb{flex:1;overflow:auto;padding:4px 18px 28px;-webkit-overflow-scrolling:touch}
.cd{background:#141c27;border-radius:16px;padding:16px;margin:0 auto 12px;max-width:640px}
.cd h3{margin:0 0 10px;font-size:16px}
.cd p{margin:0 0 10px}
.mu{color:var(--mu);font-size:13px;line-height:1.45}
.rw{display:flex;align-items:center;justify-content:space-between;gap:12px;padding:9px 0;border-top:1px solid #1f2b3b;font-size:14px;color:var(--tx);margin:0}
.rw:first-of-type{border-top:0}
.tag{font-size:11px;font-weight:700;padding:4px 9px;border-radius:10px;background:#243244;color:var(--mu);white-space:nowrap}
.tag.ok{background:#17432b;color:#7ee2a0}
.bt{margin-top:10px;padding:11px 16px;border:0;border-radius:10px;background:var(--ac);color:#06121c;font-weight:800;font-size:14px}
.tg{-webkit-appearance:none;appearance:none;width:46px;height:26px;border-radius:13px;background:#33445a;position:relative;flex:none;transition:background .2s;margin:0}
.tg::after{content:"";position:absolute;top:3px;left:3px;width:20px;height:20px;border-radius:50%;background:#fff;transition:transform .2s}
.tg:checked{background:var(--ac)}
.tg:checked::after{transform:translateX(20px)}
EOF_FILE
cat > app/src/main/assets/css/achievements.css <<'EOF_FILE'
/* Achievements (Etapa 2) */
#ach-body{padding:0 0 28px}
.abar{position:sticky;top:0;z-index:3;background:linear-gradient(#0b1118 82%,rgba(11,17,24,0));padding:6px 18px 12px}
.achips{display:flex;gap:8px;overflow-x:auto;padding:2px 0 8px;scrollbar-width:none;-webkit-overflow-scrolling:touch}
.achips::-webkit-scrollbar{display:none}
.achips button{flex:none;border:0;border-radius:18px;padding:9px 14px;background:#161f2c;color:var(--mu);font-weight:700;font-size:13px;white-space:nowrap;transition:background .2s,color .2s}
.achips button.on{background:var(--ac);color:#06121c}
.achips button small{opacity:.75;margin-left:6px;font-weight:800}
.atools{display:flex;gap:8px;flex-wrap:wrap}
.atools input,.atools select{background:#101826;color:var(--tx);border:1px solid #243244;border-radius:10px;padding:9px 12px;font-size:14px;min-width:0}
.atools input{flex:1 1 140px;width:auto}
.atools select{flex:0 1 auto;max-width:48vw}
#acontent{padding:6px 18px 0}
.aemp{max-width:520px;margin:28px auto;text-align:center;color:var(--mu);font-size:14px;line-height:1.5}

.agrid{--cs:var(--csz,132px);display:grid;grid-template-columns:repeat(auto-fill,minmax(var(--cs),1fr));gap:12px}
@media (orientation:landscape){.agrid{--cs:var(--csz,150px)}}
.acard{position:relative;aspect-ratio:1/1;border:0;padding:0;border-radius:18px;overflow:hidden;background:#141c27;color:#fff;text-align:left;transition:transform .28s cubic-bezier(.2,.8,.2,1),box-shadow .28s}
.acv{position:absolute;inset:0;width:100%;height:100%;object-fit:cover;object-position:center top;display:block}
.acv.ph{display:grid;place-items:center;font-size:44px;font-weight:800;color:rgba(255,255,255,.85)}
.ainfo{position:absolute;left:0;right:0;bottom:0;padding:30px 10px 10px;display:flex;flex-direction:column;gap:2px;background:linear-gradient(transparent,rgba(5,9,14,.94) 55%);transform:translateY(55%);opacity:0;transition:transform .28s cubic-bezier(.2,.8,.2,1),opacity .22s}
.ainfo b{font-size:13px;line-height:1.2;display:-webkit-box;-webkit-line-clamp:2;-webkit-box-orient:vertical;overflow:hidden}
.ainfo span{font-size:11px;color:#cdd8e6}
.ainfo i{display:block;height:5px;border-radius:3px;background:rgba(255,255,255,.18);overflow:hidden;margin-top:5px}
.ainfo u{display:block;height:100%;background:var(--ac);border-radius:3px;text-decoration:none}
.acard.sel{transform:scale(1.05);box-shadow:0 0 0 3px #fff,0 0 22px 2px var(--ac),0 12px 24px rgba(0,0,0,.5);z-index:2}
.acard.sel .ainfo{transform:none;opacity:1}
@media (hover:hover){
  .acard:hover{transform:scale(1.05);box-shadow:0 0 0 3px #fff,0 0 22px 2px var(--ac),0 12px 24px rgba(0,0,0,.5);z-index:2}
  .acard:hover .ainfo{transform:none;opacity:1}
}

.alist{max-width:720px;margin:0 auto}
.arow{display:flex;align-items:center;gap:12px;width:100%;border:0;border-radius:14px;background:#141c27;color:var(--tx);padding:10px;margin-bottom:8px;text-align:left}
.arow .at{flex:none;width:48px;height:48px;border-radius:10px;overflow:hidden;position:relative;background:#0d141d}
.arow .at .acv{font-size:22px}
.arow .ab{flex:1;min-width:0;display:flex;flex-direction:column;gap:2px}
.arow .ab b{font-size:14px}
.arow .ab em{font-style:normal;font-size:12px;color:#b6c3d4}
.arow .ab small{font-size:11px;color:var(--mu)}
.arow .as{flex:none;font-size:11px;font-weight:700;padding:4px 9px;border-radius:10px;background:#243244;color:var(--mu);white-space:nowrap}
.arow .as.ok{background:#17432b;color:#7ee2a0}

#pg-game{z-index:9}
.ghead{display:flex;gap:14px;align-items:center;max-width:720px;margin:0 auto 12px}
.gcov{position:relative;flex:none;width:96px;height:96px;border-radius:16px;overflow:hidden;background:#141c27}
.gcov .acv{font-size:38px}
.gmeta{flex:1;min-width:0}
.gmeta h2{margin:0 0 4px;font-size:20px;line-height:1.2}
.gmeta p{margin:0;font-size:13px;color:var(--mu)}
.gbar{height:8px;border-radius:4px;background:#1b2636;overflow:hidden;margin:10px 0 0}
.gbar u{display:block;height:100%;background:var(--ac);border-radius:4px;text-decoration:none}
.gstats{display:grid;grid-template-columns:repeat(3,1fr);gap:8px;max-width:720px;margin:0 auto 12px}
.gst{background:#141c27;border-radius:14px;padding:12px 8px;text-align:center}
.gst b{display:block;font-size:20px}
.gst span{font-size:11px;color:var(--mu)}
.glast{max-width:720px;margin:0 auto 12px;background:#141c27;border-radius:14px;padding:12px 14px;font-size:13px;color:var(--mu)}
.glast b{color:var(--tx)}
.gtabs{display:flex;gap:8px;max-width:720px;margin:0 auto 12px;overflow-x:auto;scrollbar-width:none}
.gtabs::-webkit-scrollbar{display:none}
.gtabs button{flex:none;border:0;border-radius:16px;padding:8px 14px;background:#161f2c;color:var(--mu);font-weight:700;font-size:13px}
.gtabs button.on{background:var(--ac);color:#06121c}
.ach{display:flex;gap:12px;align-items:flex-start;max-width:720px;margin:0 auto 8px;background:#141c27;border-radius:14px;padding:12px}
.ach .aic{flex:none;width:44px;height:44px;border-radius:12px;display:grid;place-items:center;background:var(--ac);color:#06121c}
.ach.lk .aic{background:#243244;color:var(--mu)}
.ach .aic svg{width:24px;height:24px;fill:currentColor}
.ach .ab{flex:1;min-width:0}
.ach .ab b{display:block;font-size:14px}
.ach .ab em{display:block;font-style:normal;font-size:12px;color:#b6c3d4;margin-top:2px}
.ach .ab small{display:block;font-size:11px;color:var(--mu);margin-top:4px}
.ach .ac{display:flex;gap:8px;margin-top:8px}
.bt.sm{margin-top:0;padding:7px 12px;font-size:12px;border-radius:9px}
.bt.dg{background:#5a1f26;color:#ffb3ba}
#asheet input[type=number]{width:100%;padding:12px;border-radius:8px;border:1px solid #2b3a4e;background:#0d141d;color:var(--tx);font-size:16px}

/* RetroAchievements e badges */
.bdg{width:100%;height:100%;object-fit:cover;display:block;border-radius:inherit}
.ach .aic.bd{background:#0d141d;padding:0;overflow:hidden;width:56px;height:56px;border-radius:10px}
.arow .at.bd{background:#0d141d}
.rapanel{max-width:720px;margin:0 auto 12px;background:#101826;border:1px solid #1f2b3b;border-radius:14px;padding:12px 14px}
.rapanel>b{display:block;font-size:14px}
.rapanel p{margin:6px 0 10px}
.rahead{display:flex;gap:12px;align-items:center}
.rahead img{width:44px;height:44px;border-radius:8px;flex:none;object-fit:cover}
.rahead b{display:block;font-size:14px}
.rahead small{display:block;color:var(--mu);font-size:11px;margin-top:2px}
#rsheet .apps{max-height:42vh}
#rsheet .ap img{width:40px;height:40px;border-radius:8px;object-fit:cover}
#rsheet input[type=text]{margin-bottom:4px}

.rast{font-size:12px;color:var(--mu);margin-top:8px;display:flex;gap:8px;align-items:center;flex-wrap:wrap;line-height:1.4}
.rast:empty{display:none}
EOF_FILE
cat > app/src/main/assets/css/settings.css <<'EOF_FILE'
/* Settings (Etapa 3) */
.st-sec{padding:0}
.st-h{width:100%;display:flex;justify-content:space-between;align-items:center;gap:12px;background:none;border:0;color:var(--tx);padding:16px;text-align:left}
.st-h b{display:block;font-size:16px}
.st-h small{display:block;color:var(--mu);font-size:12px;margin-top:2px}
.st-h i{flex:none;width:9px;height:9px;border-right:2px solid var(--mu);border-bottom:2px solid var(--mu);transform:rotate(45deg);transition:transform .2s}
.st-sec.open .st-h i{transform:rotate(-135deg)}
.st-b{display:none;padding:0 16px 16px}
.st-sec.open .st-b{display:block}
.rw small.hn{display:block;color:var(--mu);font-size:11px;margin-top:2px;font-weight:400}
.rw>span{min-width:0}
.sel2{background:#101826;color:var(--tx);border:1px solid #243244;border-radius:10px;padding:8px 10px;font-size:14px;max-width:52%}
.st-b input[type=password],.st-b input[type=url]{width:100%;padding:12px;border-radius:8px;border:1px solid #2b3a4e;background:#0d141d;color:var(--tx);font-size:15px}
.st-b input[type=text],.st-b input[type=password],.st-b input[type=url]{margin-top:6px}
.sub{background:#101826;border-radius:12px;padding:12px;margin-top:12px}
.sub h4{margin:0 0 6px;font-size:14px;display:flex;justify-content:space-between;align-items:center;gap:8px}
.sub label{margin:10px 0 0}
.sub .fr{display:flex;gap:8px;align-items:center}
.sub .fr input{flex:1}
.sub .fr button{flex:none;margin-top:6px;border:0;border-radius:8px;background:#243244;color:var(--tx);padding:11px 12px;font-size:12px;font-weight:700}
.sub details{margin-top:10px;color:var(--mu);font-size:12px;line-height:1.5}
.sub summary{color:var(--tx);font-weight:700;font-size:13px}
.sub ol{margin:6px 0 0;padding-left:18px}
.st-msg{margin-top:8px;font-size:12px;color:var(--mu);word-break:break-word}
.btrow{display:flex;gap:8px;flex-wrap:wrap}
.bt.ghost{background:#243244;color:var(--tx)}
.bt:disabled{opacity:.45}
.swatches{display:flex;gap:8px;flex-wrap:wrap;justify-content:flex-end}
.swatches button{width:30px;height:30px;border-radius:50%;border:2px solid transparent;padding:0}
.swatches button.on{border-color:#fff}
.swatches .auto{background:conic-gradient(#1a9fff,#4cd964,#ff9f1a,#ff5fa2,#7a3cff,#1a9fff)}
body.reduce *,body.reduce *::before,body.reduce *::after{transition-duration:.01s!important;animation-duration:.01s!important;animation-delay:0s!important}
body.nohint .hint{display:none}
body.noarrows .nav{display:none}
EOF_FILE
cat > app/src/main/assets/css/gamehub.css <<'EOF_FILE'
/* Game Hub (estilo Hydra) */
.play.ghost{background:rgba(255,255,255,.14);color:var(--tx);box-shadow:none;margin-right:8px;font-weight:700}
#pg-hub{z-index:9;padding:0}
#pg-hub .pb{padding:0 0 32px}
.hhero{position:relative;height:min(44vh,270px);background-size:cover;background-position:center top;background-color:#101826}
.hhero.cv{background-position:center}
.hshade{position:absolute;inset:0;background:linear-gradient(180deg,rgba(11,17,24,.55) 0%,rgba(11,17,24,0) 35%,rgba(11,17,24,.85) 82%,#0b1118 100%)}
.hback{position:absolute;top:calc(10px + env(safe-area-inset-top,0px));left:14px}
.hbar{position:absolute;left:0;right:0;bottom:12px;display:flex;align-items:flex-end;gap:14px;padding:0 18px}
.hico{width:64px;height:64px;border-radius:14px;object-fit:cover;box-shadow:0 6px 18px rgba(0,0,0,.5);flex:none;background:#101826}
.hid{min-width:0;display:flex;flex-direction:column;gap:4px}
.hid h2{margin:0;font-size:24px;line-height:1.1;text-shadow:0 2px 12px rgba(0,0,0,.7)}
.hlogo{max-height:84px;max-width:min(70vw,360px);object-fit:contain;object-position:left bottom;filter:drop-shadow(0 4px 12px rgba(0,0,0,.6))}
.hid small{color:#cdd8e6;font-size:12px}
.hact{display:flex;gap:8px;flex-wrap:wrap;padding:12px 18px 4px;max-width:720px;margin:0 auto}
.hact .bt{margin:0}
#htabs{padding:0 18px;margin-top:8px}
.hsec{max-width:720px;margin:0 auto;padding:12px 18px}
.hsyn{white-space:pre-line;font-size:14px;line-height:1.55;color:#d3dcea}
.hvid{display:flex;gap:12px;align-items:center;background:#141c27;border-radius:12px;padding:8px;margin-bottom:8px;width:100%;border:0;color:var(--tx);text-align:left}
.hvid .vt{position:relative;flex:none;width:128px;aspect-ratio:16/9;border-radius:8px;overflow:hidden;background:#000}
.hvid .vt img{width:100%;height:100%;object-fit:cover;display:block}
.hvid .vt::after{content:"\25B6";position:absolute;inset:0;display:grid;place-items:center;color:#fff;font-size:22px;text-shadow:0 2px 8px #000;background:rgba(0,0,0,.25)}
.hshots{display:grid;grid-template-columns:repeat(auto-fill,minmax(150px,1fr));gap:8px}
.hshots img{width:100%;aspect-ratio:16/9;object-fit:cover;border-radius:10px;display:block;background:#101826}
#hview{position:fixed;inset:0;background:rgba(0,0,0,.93);z-index:25;display:none;align-items:center;justify-content:center}
#hview.open{display:flex}
#hview img{max-width:100%;max-height:100%;object-fit:contain}
.grid.hw{grid-template-columns:repeat(auto-fill,minmax(170px,1fr))}
.grid.hw .gi{aspect-ratio:16/9}
.grid.hl{grid-template-columns:repeat(auto-fill,minmax(150px,1fr))}
.grid.hl .gi{aspect-ratio:16/9;background:#1b2636}
.grid.hl .gi img{object-fit:contain}
.grid.hq{grid-template-columns:repeat(auto-fill,minmax(84px,1fr))}
.grid.hq .gi{aspect-ratio:1;background:#1b2636}
.grid.hq .gi img{object-fit:contain}
.ach .aic.bd img{filter:none}
.ach.lk .bdg{filter:grayscale(.6) opacity(.8)}
EOF_FILE
cat > app/src/main/assets/js/nav.js <<'EOF_FILE'
/* Navegação lateral (compacta e expandida), páginas e Settings. Etapa 1. */
(function(){
"use strict";
var $=function(s){return document.querySelector(s)};
var COMP=76,EXP=244,PAD=16;
var w=0,raf=0,cur="home",D=null,sup=false;
var side=$("#side"),scrim=$("#scrim"),edge=$("#edge");
var rmo=false;try{rmo=matchMedia("(prefers-reduced-motion: reduce)").matches}catch(e){}
try{window.bpFx=localStorage.getItem("bp_fx")!=="0"}catch(e){window.bpFx=true}
window.bpPage="home";
try{window.bpVer=(window.Native&&Native.version())||"alpha0.0.16"}catch(e){window.bpVer="alpha0.0.16"}
var vEl=$("#ver");if(vEl)vEl.textContent=window.bpVer;
function esc(s){return String(s).replace(/[&<>"]/g,function(c){return{"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;"}[c]})}

/* ---- painel: largura controlada (0 = fechado, 76 = só ícones, 244 = completo) ---- */
function setW(x){w=Math.max(0,Math.min(EXP,x));
  side.style.width=w+"px";side.style.visibility=w>1?"visible":"hidden";
  var iw=Math.max(0,w-PAD*2);side.style.setProperty("--iw",iw+"px");side.style.setProperty("--ex",Math.min(10,iw/4.4)+"px");
  side.style.setProperty("--lab",String(Math.max(0,Math.min(1,(w-COMP)/(EXP-COMP)))));
  side.classList.toggle("exp",w>(COMP+EXP)/2);
  scrim.style.opacity=String(Math.min(1,w/EXP)*0.55);
  scrim.style.pointerEvents=w>4?"auto":"none";
  edge.style.display=w>4?"none":"block"}
function tween(to){cancelAnimationFrame(raf);var from=w;
  if(rmo||window.bpReduce||from===to){setW(to);return}
  var t0=performance.now(),d=Math.max(160,Math.min(320,Math.abs(to-from)*1.5));
  (function step(t){var k=Math.min(1,(t-t0)/d);k=1-Math.pow(1-k,3);setW(from+(to-from)*k);if(k<1)raf=requestAnimationFrame(step)})(t0)}
function openM(){tween(EXP)}
function closeM(){tween(0)}
function toggleM(){if(w>4)closeM();else openM()}
function expandToggle(){tween(w>=EXP-2?COMP:EXP)}

/* ---- gesto: acompanha o dedo em tempo real ---- */
function pd(e){if(e.pointerType==="mouse"&&e.button!==0)return;cancelAnimationFrame(raf);
  D={id:e.pointerId,x0:e.clientX,y0:e.clientY,w0:w,on:false,fe:e.currentTarget===edge,h:[[performance.now(),e.clientX]]};
  if(D.fe){D.on=true;try{e.currentTarget.setPointerCapture(e.pointerId)}catch(x){}}}
function pm(e){if(!D||e.pointerId!==D.id)return;
  var dx=e.clientX-D.x0,dy=e.clientY-D.y0;
  if(!D.on){if(Math.abs(dx)<8&&Math.abs(dy)<8)return;
    if(Math.abs(dy)>Math.abs(dx)){D=null;return}
    D.on=true;try{e.currentTarget.setPointerCapture(e.pointerId)}catch(x){}}
  sup=true;D.h.push([performance.now(),e.clientX]);if(D.h.length>6)D.h.shift();
  setW(D.fe?e.clientX:D.w0+dx)}
function pu(e){if(!D||e.pointerId!==D.id)return;
  var d=D;D=null;if(!d.on)return;
  var now=performance.now(),h=d.h.filter(function(s){return now-s[0]<100}),v=0;
  if(h.length>1)v=(h[h.length-1][1]-h[0][1])/Math.max(1,h[h.length-1][0]-h[0][0]);
  var t;
  if(w<44)t=0;
  else if(w>=EXP*0.8||(v>0.9&&w>COMP*0.6))t=EXP;
  else if(v<-0.9)t=0;
  else t=COMP;
  tween(t);setTimeout(function(){sup=false},60)}
[edge,side,scrim].forEach(function(el){
  el.addEventListener("pointerdown",pd);el.addEventListener("pointermove",pm);
  el.addEventListener("pointerup",pu);el.addEventListener("pointercancel",pu)});
[side,scrim].forEach(function(el){el.addEventListener("click",function(e){if(sup){e.stopImmediatePropagation();e.preventDefault()}},true)});
scrim.addEventListener("click",closeM);
$("#sidetg").addEventListener("click",expandToggle);
[].forEach.call(document.querySelectorAll("#side .it"),function(b){b.addEventListener("click",function(){go(b.dataset.p);closeM()})});
document.addEventListener("click",function(e){var b=e.target.closest&&e.target.closest("#navbtn,[data-menu]");if(b)toggleM()});

/* ---- páginas ---- */
function go(p){cur=p;window.bpPage=p;if(window.Ach&&Ach.closeGame)Ach.closeGame(true);if(window.Hub&&Hub.close)Hub.close(true);
  document.body.dataset.page=p;document.body.classList.toggle("onpage",p!=="home");
  [].forEach.call(document.querySelectorAll("#side .it"),function(b){var on=b.dataset.p===p;b.classList.toggle("on",on);if(on)b.setAttribute("aria-current","page");else b.removeAttribute("aria-current")});
  [["ach","achievements"],["set","settings"]].forEach(function(k){var e=$("#pg-"+k[0]),on=p===k[1];e.classList.toggle("show",on);e.setAttribute("aria-hidden",on?"false":"true")});
  if(p==="achievements")renderAch();
  if(p==="settings")renderSet()}
function games(){try{return JSON.parse(localStorage.getItem("bp_games")||"[]")}catch(e){return[]}}

function renderAch(){if(window.Ach)Ach.render()}

function renderSet(){if(window.Settings)Settings.render()}
try{new MutationObserver(function(){var m=$("#msheet");if(m&&!m.classList.contains("open")&&cur==="settings")renderSet()}).observe($("#msheet"),{attributes:true,attributeFilter:["class"]})}catch(e){}

/* ---- botão voltar do Android ---- */
window.onBack=function(){
  var ids=["vsheet","rsheet","asheet","csheet","lsheet","msheet","sheet"];
  for(var i=0;i<ids.length;i++){var e=document.getElementById(ids[i]);if(e&&e.classList.contains("open")){e.classList.remove("open");return true}}
  if(w>4){closeM();return true}
  if(window.Hub&&Hub.back&&Hub.back())return true;
  if(window.Ach&&Ach.back&&Ach.back())return true;
  if(cur!=="home"){go("home");return true}
  return false};

setW(0);go(window.bpStart==="achievements"||window.bpStart==="settings"?window.bpStart:"home");
})();
EOF_FILE
cat > app/src/main/assets/js/db.js <<'EOF_FILE'
/* Camada de dados (Etapa 4): banco SQLite nativo. Sem o app (navegador), tudo vira "indisponível" e o resto usa o armazenamento local. */
(function(){
"use strict";
var N=window.Native,avail=!!(N&&N.dbQuery&&N.dbExec&&N.dbBatch);
function jparse(s){try{return JSON.parse(s)}catch(e){return null}}
function q(sql,a){if(!avail)return[];try{var r=JSON.parse(N.dbQuery(sql,JSON.stringify(a||[])));return Array.isArray(r)?r:[]}catch(e){return[]}}
function x(sql,a){if(!avail)return false;try{return N.dbExec(sql,JSON.stringify(a||[]))==="ok"}catch(e){return false}}
function b(list){if(!avail)return false;if(!list.length)return true;
  try{return N.dbBatch(JSON.stringify(list.map(function(s){return{sql:s[0],args:s[1]||[]}})))==="ok"}catch(e){return false}}
function platOf(g){if(g.emu&&g.emu.pkg)return({ppsspp:"PSP",nether:"PS2",duck:"PS1",yuzu:"Switch"})[g.emu.preset]||"Emulador";return"Android"}

function syncGames(arr){
  if(!avail||!Array.isArray(arr))return;
  var L=[["DELETE FROM games",[]]];
  arr.forEach(function(g,i){L.push(["INSERT OR REPLACE INTO games(id,ord,name,pkg,platform,data) VALUES(?,?,?,?,?,?)",[g.id,i,g.name||"",g.pkg||"",platOf(g),JSON.stringify(g)]])});
  if(arr.length)["achievements","links","history"].forEach(function(t){L.push(["DELETE FROM "+t+" WHERE game_id NOT IN (SELECT id FROM games)",[]])});
  b(L)}
function loadGames(){
  var out=[];q("SELECT data FROM games ORDER BY ord").forEach(function(r){var g=jparse(r.data);if(g&&g.id)out.push(g)});
  return out}

function cacheGet(key,ttl){var r=q("SELECT value,fetched FROM cache WHERE key=?",[key])[0];
  if(!r||Date.now()-(r.fetched||0)>ttl)return null;return jparse(r.value)}
function cacheSet(key,val){x("INSERT OR REPLACE INTO cache(key,value,fetched) VALUES(?,?,?)",[key,JSON.stringify(val),Date.now()])}
function kvGet(k){var r=q("SELECT value FROM kv WHERE key=?",[k])[0];return r?r.value:null}
function kvSet(k,v){if(v==null||v==="")x("DELETE FROM kv WHERE key=?",[k]);else x("INSERT OR REPLACE INTO kv(key,value) VALUES(?,?)",[k,String(v)])}
function info(){if(!avail)return null;return jparse(N.dbInfo())}

/* migração única: conquistas personalizadas antigas (bp_ach) e biblioteca (bp_games) */
function migrate(){
  if(!avail)return;
  try{
    if(localStorage.getItem("db_mig")==="1")return;
    var games=jparse(localStorage.getItem("bp_games")||"[]")||[];
    if(games.length)syncGames(games);
    var old=jparse(localStorage.getItem("bp_ach")||"{}")||{},L=[];
    Object.keys(old).forEach(function(gid){(old[gid]||[]).forEach(function(a,i){
      var ext=String(a.id||("m"+i)),at=a.unlocked?(a.ts||Date.now()):null;
      L.push(["INSERT OR IGNORE INTO achievements(game_id,source,ext_id,title,description,points,secret,unlocked,unlocked_at,order_idx) VALUES(?,?,?,?,?,?,?,?,?,?)",[gid,"custom",ext,a.name||"",a.desc||"",a.pts||0,a.secret?1:0,a.unlocked?1:0,at,i]]);
      if(a.unlocked)L.push(["INSERT INTO history(game_id,source,ext_id,title,at,kind) VALUES(?,?,?,?,?,?)",[gid,"custom",ext,a.name||"",at,"unlock"]])})});
    if(b(L))localStorage.setItem("db_mig","1")
  }catch(e){}}

function exportData(){return{custom:q("SELECT * FROM achievements WHERE source='custom'"),links:q("SELECT * FROM links"),history:q("SELECT * FROM history WHERE source='custom'")}}
function importData(o){
  if(!avail||!o)return;var L=[];
  (o.custom||[]).forEach(function(r){L.push(["INSERT OR IGNORE INTO achievements(game_id,source,ext_id,title,description,points,secret,badge,order_idx,unlocked,unlocked_at,hardcore,extra) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)",[r.game_id,r.source||"custom",r.ext_id,r.title,r.description,r.points||0,r.secret||0,r.badge||"",r.order_idx||0,r.unlocked||0,r.unlocked_at||null,r.hardcore||0,r.extra||null]])});
  (o.links||[]).forEach(function(r){L.push(["INSERT OR REPLACE INTO links(game_id,source,ext_game_id,title,console_id,console_name,image,num_ach,linked_at,meta) VALUES(?,?,?,?,?,?,?,?,?,?)",[r.game_id,r.source,r.ext_game_id,r.title,r.console_id||0,r.console_name||"",r.image||"",r.num_ach||0,r.linked_at||Date.now(),r.meta||null]])});
  (o.history||[]).forEach(function(r){L.push(["INSERT INTO history(game_id,source,ext_id,title,at,kind) VALUES(?,?,?,?,?,?)",[r.game_id,r.source,r.ext_id,r.title,r.at,r.kind||"unlock"]])});
  b(L)}

window.DB={available:avail,q:q,x:x,batch:b,syncGames:syncGames,loadGames:loadGames,cacheGet:cacheGet,cacheSet:cacheSet,kvGet:kvGet,kvSet:kvSet,info:info,exportData:exportData,importData:importData,migrate:migrate};
migrate();
})();
EOF_FILE
cat > app/src/main/assets/js/achievements.js <<'EOF_FILE'
/* Achievements: biblioteca em grade, filtros, página do jogo, conquistas personalizadas e do RetroAchievements.
   Dados reais, vindos do banco SQLite do app. Nenhuma conquista é inventada: cada uma mostra a origem. */
(function(){
"use strict";
var $=function(s){return document.querySelector(s)};
var KEY="bp_ach",UIKEY="bp_achui";
var st={view:"games",q:"",plat:"",sort:"name",sel:null,game:null,gtab:"all"};
var db={},links={},instSet=null,qt=0;
try{var u=JSON.parse(localStorage.getItem(UIKEY)||"{}");if(u.view)st.view=u.view;if(u.sort)st.sort=u.sort;if(u.plat!=null)st.plat=u.plat}catch(e){}
function saveUi(){try{localStorage.setItem(UIKEY,JSON.stringify({view:st.view,sort:st.sort,plat:st.plat}))}catch(e){}}
function esc(s){return String(s==null?"":s).replace(/[&<>"]/g,function(c){return{"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;"}[c]})}
function jparse(s){try{return JSON.parse(s)}catch(e){return null}}
function norm(s){return String(s||"").toLowerCase().normalize("NFD").replace(/[\u0300-\u036f]/g,"")}
function games(){try{return JSON.parse(localStorage.getItem("bp_games")||"[]")}catch(e){return[]}}
function toast(m){var t=$("#toast");if(!t)return;t.textContent=m;t.classList.add("on");clearTimeout(toast.h);toast.h=setTimeout(function(){t.classList.remove("on")},2600)}
function grad(h){h=+h||200;return"linear-gradient(160deg,hsl("+h+" 70% 48%),hsl("+((h+50)%360)+" 60% 14%))"}
function cmp(a,b){return String(a.name).localeCompare(String(b.name),"pt-BR")}
function fmt(ts){if(!ts)return"";var d=new Date(ts);return d.toLocaleDateString("pt-BR")+" "+d.toLocaleTimeString("pt-BR",{hour:"2-digit",minute:"2-digit"})}
function useDb(){return !!(window.DB&&DB.available)}
var ICO_TROPHY='<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M19 5h-2V3H7v2H5c-1.1 0-2 .9-2 2v1c0 2.55 1.92 4.63 4.39 4.94.63 1.5 1.98 2.63 3.61 2.96V19H7v2h10v-2h-4v-3.1c1.63-.33 2.98-1.46 3.61-2.96C19.08 12.63 21 10.55 21 8V7c0-1.1-.9-2-2-2zM5 8V7h2v3.82C5.84 10.4 5 9.3 5 8zm14 0c0 1.3-.84 2.4-2 2.82V7h2v1z"/></svg>';
var ICO_LOCK='<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M18 8h-1V6c0-2.76-2.24-5-5-5S7 3.24 7 6v2H6c-1.1 0-2 .9-2 2v10c0 1.1.9 2 2 2h12c1.1 0 2-.9 2-2V10c0-1.1-.9-2-2-2zm-6 9c-1.1 0-2-.9-2-2s.9-2 2-2 2 .9 2 2-.9 2-2 2zm3.1-9H8.9V6c0-1.71 1.39-3.1 3.1-3.1 1.71 0 3.1 1.39 3.1 3.1v2z"/></svg>';
var SRC={custom:"Personalizada",retro:"RetroAchievements",steam:"Steam",vortex:"VORTEX Achievements",local:"Leitor local",xbox:"Xbox"};
var TYPE={progression:"Progressão",win_condition:"Vitória",missable:"Perdível"};
function srcName(a){return SRC[a.src||"custom"]||"Outra fonte"}
function own(a){return !a.src||a.src==="custom"}

/* ---- armazenamento (SQLite no app; armazenamento local no navegador) ---- */
function loadDb(){
  db={};links={};
  if(useDb()){
    DB.q("SELECT * FROM achievements ORDER BY game_id,source,order_idx,id").forEach(function(r){
      (db[r.game_id]=db[r.game_id]||[]).push({id:r.id,name:r.title,desc:r.description,pts:r.points||0,secret:!!r.secret,unlocked:!!r.unlocked,ts:r.unlocked_at||null,src:r.source,badge:r.badge||"",hc:!!r.hardcore,ex:jparse(r.extra)||{}})});
    DB.q("SELECT * FROM links WHERE source='retro'").forEach(function(l){l.metaObj=jparse(l.meta)||{};links[l.game_id]=l})
  }else{try{db=JSON.parse(localStorage.getItem(KEY)||"{}")||{}}catch(e){db={}}}}
function saveLs(){try{localStorage.setItem(KEY,JSON.stringify(db))}catch(e){toast("Sem espaço para salvar")}}
function addCustom(gid,a){
  if(useDb()){
    var ext="a"+Date.now().toString(36)+Math.random().toString(36).slice(2,6);
    DB.x("INSERT INTO achievements(game_id,source,ext_id,title,description,points,secret,unlocked,order_idx) VALUES(?,?,?,?,?,?,?,0,?)",[gid,"custom",ext,a.name,a.desc,a.pts,a.secret?1:0,(db[gid]||[]).length]);loadDb()
  }else{a.id="a"+Date.now().toString(36)+Math.random().toString(36).slice(2,6);(db[gid]=db[gid]||[]).push(a);saveLs()}}
function toggleAch(gid,a){
  a.unlocked=!a.unlocked;a.ts=a.unlocked?Date.now():null;
  if(useDb()){
    DB.batch([["UPDATE achievements SET unlocked=?,unlocked_at=? WHERE id=?",[a.unlocked?1:0,a.ts,a.id]]].concat(a.unlocked?[["INSERT INTO history(game_id,source,ext_id,title,at,kind) VALUES(?,?,?,?,?,?)",[gid,"custom",String(a.id),a.name,a.ts,"unlock"]]]:[["DELETE FROM history WHERE game_id=? AND source='custom' AND ext_id=?",[gid,String(a.id)]]]))
  }else saveLs()}
function delAch(gid,a){
  if(useDb()){DB.x("DELETE FROM achievements WHERE id=? AND source='custom'",[a.id]);loadDb()}
  else{db[gid]=(db[gid]||[]).filter(function(x){return x!==a});saveLs()}}

/* ---- dados derivados ---- */
function platOf(g){if(g.emu&&g.emu.pkg)return({ppsspp:"PSP",nether:"PS2",duck:"PS1",yuzu:"Switch"})[g.emu.preset]||"Emulador";return"Android"}
function isInst(g){
  if(g.emu&&g.emu.pkg)return !!g.rom&&(!instSet||instSet.has(g.emu.pkg));
  return !!g.pkg&&(!instSet||instSet.has(g.pkg))}
function achOf(g){return db[g.id]||[]}
function stats(g){var a=achOf(g),u=a.filter(function(x){return x.unlocked}),last=0;
  u.forEach(function(x){if(x.ts>last)last=x.ts});
  return{total:a.length,unl:u.length,pct:a.length?Math.round(u.length/a.length*100):0,last:last}}
function visible(a){return !(a.secret&&!a.unlocked)}

function gameList(){
  var l=games();
  if(st.view==="inst")l=l.filter(isInst);
  if(st.plat)l=l.filter(function(g){return platOf(g)===st.plat});
  if(st.q){var q=norm(st.q);l=l.filter(function(g){return norm(g.name).indexOf(q)>-1})}
  var s=st.sort;
  l.sort(function(a,b){var A=stats(a),B=stats(b);
    if(s==="progress")return B.pct-A.pct||B.unl-A.unl||cmp(a,b);
    if(s==="count")return B.total-A.total||cmp(a,b);
    if(s==="recent")return B.last-A.last||cmp(a,b);
    return cmp(a,b)});
  return l}
function achItems(){
  var out=[],q=norm(st.q);
  games().forEach(function(g){
    if(st.plat&&platOf(g)!==st.plat)return;
    achOf(g).forEach(function(a){
      if(st.view==="unl"&&!a.unlocked)return;
      if(st.view==="loc"&&a.unlocked)return;
      if(q&&norm(a.name+" "+(visible(a)?a.desc:"")+" "+g.name).indexOf(q)<0)return;
      out.push({g:g,a:a,s:stats(g)})})});
  var s=st.sort,nm=function(x,y){return String(x.a.name).localeCompare(String(y.a.name),"pt-BR")};
  out.sort(function(x,y){
    if(s==="progress")return y.s.pct-x.s.pct||nm(x,y);
    if(s==="count")return y.s.total-x.s.total||nm(x,y);
    if(s==="recent")return (y.a.ts||0)-(x.a.ts||0)||nm(x,y);
    return nm(x,y)});
  return out}

/* ---- barra superior ---- */
var VIEWS=[["inst","Jogos instalados"],["games","Todos os jogos"],["ach","Todas as conquistas"],["unl","Desbloqueadas"],["loc","Bloqueadas"]];
var SORTS=[["name","Nome"],["progress","Progresso"],["count","Qtd. de conquistas"],["recent","Desbloqueio recente"]];
function counts(){
  var gs=games(),tot=0,unl=0;
  gs.forEach(function(g){var s=stats(g);tot+=s.total;unl+=s.unl});
  return{inst:gs.filter(isInst).length,games:gs.length,ach:tot,unl:unl,loc:tot-unl}}
function barHtml(){
  var c=counts(),plats={};
  games().forEach(function(g){plats[platOf(g)]=1});
  var h='<div class="abar"><div class="achips" id="achips">';
  VIEWS.forEach(function(v){h+='<button data-v="'+v[0]+'">'+v[1]+'<small>'+c[v[0]]+'</small></button>'});
  h+='</div><div class="atools"><input type="search" id="aq" placeholder="Pesquisar" autocomplete="off" value="'+esc(st.q)+'">';
  h+='<select id="apl"><option value="">Todas as plataformas</option>';
  Object.keys(plats).sort().forEach(function(p){h+='<option value="'+esc(p)+'"'+(st.plat===p?" selected":"")+'>'+esc(p)+'</option>'});
  h+='</select><select id="aso">';
  SORTS.forEach(function(s){h+='<option value="'+s[0]+'"'+(st.sort===s[0]?" selected":"")+'>'+s[1]+'</option>'});
  return h+'</select></div><div class="rast" id="arastatus"></div><div class="rast" id="alstatus"></div></div><div id="acontent"></div>'}
function updChips(){
  var c=counts();
  [].forEach.call(document.querySelectorAll("#achips button"),function(b){var s=b.querySelector("small");if(s)s.textContent=c[b.dataset.v]})}

/* ---- conteúdo ---- */
function cover(g){
  if(g.cover)return'<img class="acv" src="'+esc(g.cover)+'" alt="" loading="lazy" decoding="async">';
  return'<div class="acv ph" style="background:'+grad(g.hue)+'"><span>'+esc(String(g.name||"?").charAt(0).toUpperCase())+'</span></div>'}
function empty(m){return'<div class="aemp">'+m+'</div>'}
function paintGrid(c){
  var l=gameList();
  if(!games().length){c.innerHTML=empty("Sua biblioteca está vazia. Adicione jogos na Home para vê-los aqui.");return}
  if(!l.length){c.innerHTML=empty(st.view==="inst"&&!st.q&&!st.plat?"Nenhum jogo instalado foi identificado. Veja a aba Todos os jogos.":"Nenhum jogo encontrado com esses filtros.");return}
  var h='<div class="agrid" id="agrid">';
  l.forEach(function(g){var s=stats(g);
    h+='<button class="acard'+(st.sel===g.id?" sel":"")+'" data-id="'+esc(g.id)+'" aria-label="'+esc(g.name)+'">'+cover(g)+
       '<div class="ainfo"><b>'+esc(g.name)+'</b><span>'+(s.total?s.pct+"% concluído":"Sem conquistas")+'</span><span>'+s.unl+" / "+s.total+' conquistas</span><i><u style="width:'+s.pct+'%"></u></i></div></button>'});
  c.innerHTML=h+"</div>"}
function badge(a,size){
  if((a.src==="xbox"||a.src==="local")&&a.badge)return'<img class="bdg" src="'+esc(a.badge)+'" alt="" loading="lazy" decoding="async">';
  if(a.src==="retro"&&a.badge&&window.Retro)return'<img class="bdg" src="'+esc(Retro.badgeUrl(a.badge,a.unlocked))+'" alt="" loading="lazy" decoding="async">';
  return a.unlocked?ICO_TROPHY:ICO_LOCK}
function paintList(c){
  var l=achItems();
  if(!l.length){
    var any=counts().ach>0;
    c.innerHTML=empty(any?"Nenhuma conquista encontrada com esses filtros.":"Nenhuma conquista ainda. Abra um jogo, crie conquistas personalizadas ou vincule um jogo de emulador ao RetroAchievements.");return}
  var h='<div class="alist">';
  l.forEach(function(x){var a=x.a;
    h+='<button class="arow" data-g="'+esc(x.g.id)+'"><span class="at'+((a.src==="retro"||a.src==="xbox"||a.src==="local")?" bd":"")+'">'+((a.src==="retro"||a.src==="xbox"||a.src==="local")&&a.badge?badge(a):cover(x.g))+'</span><span class="ab"><b>'+esc(a.name)+'</b><em>'+esc(visible(a)?(a.desc||"Sem descrição"):"Conquista secreta")+'</em><small>'+esc(x.g.name)+' · '+srcName(a)+(a.unlocked&&a.ts?" · "+fmt(a.ts):"")+'</small></span><span class="as'+(a.unlocked?" ok":"")+'">'+(a.unlocked?"Desbloqueada":"Bloqueada")+'</span></button>'});
  c.innerHTML=h+"</div>"}
function paint(){
  var c=$("#acontent");if(!c)return;
  [].forEach.call(document.querySelectorAll("#achips button"),function(b){b.classList.toggle("on",b.dataset.v===st.view)});
  if(st.view==="inst"||st.view==="games")paintGrid(c);else paintList(c)}

function render(){
  loadDb();instSet=null;
  try{if(window.Native&&Native.installedPkgs)instSet=new Set(JSON.parse(Native.installedPkgs()))}catch(e){instSet=null}
  var body=$("#ach-body");if(!body)return;
  body.innerHTML=barHtml();
  [].forEach.call(document.querySelectorAll("#achips button"),function(b){b.onclick=function(){st.view=b.dataset.v;st.sel=null;saveUi();paint()}});
  $("#aq").oninput=function(){var v=this.value;clearTimeout(qt);qt=setTimeout(function(){st.q=v.trim();paint()},120)};
  $("#apl").onchange=function(){st.plat=this.value;saveUi();paint()};
  $("#aso").onchange=function(){st.sort=this.value;saveUi();paint()};
  $("#alstatus").addEventListener("click",function(e){if(e.target.closest("[data-lst]"))localRun(true)});
  $("#arastatus").addEventListener("click",function(e){
    var b=e.target.closest("[data-rast]");if(!b)return;
    if(b.dataset.rast==="now")autoRun(true);
    else if(b.dataset.rast==="pend"){var p=Retro.pending();if(p.length)openGame(p[0])}
    else if(b.dataset.rast==="cfg"){var it=document.querySelector('#side .it[data-p=settings]');if(it)it.click()}});
  $("#acontent").addEventListener("click",function(e){
    var c=e.target.closest(".acard");
    if(c){var id=c.dataset.id;
      if(st.sel===id)openGame(id);
      else{st.sel=id;[].forEach.call(document.querySelectorAll(".acard"),function(x){x.classList.toggle("sel",x===c)})}
      return}
    var r=e.target.closest(".arow");if(r)openGame(r.dataset.g)});
  paint();showRa();autoRun(false);xbRun(false);showLocal();localRun(false)}
function refresh(){loadDb();updChips();paint();if(st.game)paintGame()}

/* ---- RetroAchievements: estado e automação ---- */
function raEmuGames(){return games().filter(function(g){return g.emu&&g.emu.pkg})}
function setRast(m){var e=$("#arastatus");if(e)e.innerHTML='<span>'+esc(m)+'</span>'}
function showRa(){
  var e=$("#arastatus");if(!e)return;
  if(!window.Retro||!useDb()||!raEmuGames().length){e.innerHTML="";return}
  if(!Retro.configured()){e.innerHTML='<span>RetroAchievements: configure seu usuário e a chave em Settings para puxar as conquistas dos jogos de emulador.</span><button class="bt ghost sm" data-rast="cfg" style="margin:0">Configurar</button>';return}
  var sum=DB.kvGet("ra:summary"),last=Number(DB.kvGet("ra:last")||0),pend=Retro.pending().length;
  e.innerHTML='<span>RetroAchievements: '+esc(sum||"ainda não sincronizado")+(last?" · "+fmt(last):"")+'</span>'+
    '<button class="bt ghost sm" data-rast="now" style="margin:0">Atualizar agora</button>'+(pend?'<button class="bt sm" data-rast="pend" style="margin:0">Revisar '+pend+' pendente(s)</button>':"")}
function showLocal(){
  var e=$("#alstatus");if(!e)return;
  if(!window.Local||!Local.folder()){e.innerHTML="";return}
  var s=Local.summary();
  e.innerHTML='<span>Leitor local: '+esc(s.text||"ainda não lido")+(s.last?" · "+fmt(s.last):"")+'</span><button class="bt ghost sm" data-lst="now" style="margin:0">Ler agora</button>'}
function localRun(force){
  if(!window.Local||(!force&&!Local.auto()))return;
  Local.scan({force:force,onMsg:function(m){var e=$("#alstatus");if(e)e.innerHTML="<span>"+esc(m)+"</span>"}}).then(function(r){showLocal();if(r&&!r.skip&&!r.busy)refresh()})}
function xbRun(force){if(window.Xbox&&useDb()&&Xbox.configured())Xbox.autoAll({force:force,onMsg:setRast}).then(function(r){if(r&&!r.skip)refresh()})}
function autoRun(force){
  if(!window.Retro||!useDb()||!raEmuGames().length||!Retro.configured())return;
  Retro.autoAll({force:force,onMsg:setRast}).then(function(r){showRa();if(r&&!r.skip&&!r.busy)refresh()})}

/* ---- página do jogo ---- */
function findGame(id){return games().filter(function(g){return g.id===id})[0]}
function openGame(id){st.game=id;st.gtab="all";paintGame();var p=$("#pg-game");p.classList.add("show");p.setAttribute("aria-hidden","false")}
function closeGame(silent){
  var p=$("#pg-game");if(!p||!p.classList.contains("show"))return false;
  p.classList.remove("show");p.setAttribute("aria-hidden","true");st.game=null;
  if(!silent){var b=$("#ach-body");if(b&&b.firstChild){var sc=b.scrollTop;render();b.scrollTop=sc}}
  return true}
function pct(n,t){return t?Math.round(n/t*1000)/10:0}
function achRow(a,players){
  var lk=!a.unlocked,ex=a.ex||{},meta=[];
  meta.push(lk?"Bloqueada":"Desbloqueada"+(a.ts?" em "+fmt(a.ts):""));
  meta.push("Origem: "+srcName(a));
  if(a.pts)meta.push(a.pts+" pts");
  if(a.secret)meta.push("Secreta");
  if(a.hc&&a.unlocked)meta.push("Hardcore");
  if(a.src==="retro"){if(ex.ty&&TYPE[ex.ty])meta.push(TYPE[ex.ty]);if(players&&ex.n!=null)meta.push(pct(ex.n,players)+"% dos jogadores")}
  if(a.src==="xbox"&&ex.pr!=null)meta.push(ex.pr+"% dos jogadores");
  var how=visible(a)?(a.desc||"Sem descrição"):"Conquista secreta: a descrição aparece ao desbloquear.";
  return'<div class="ach'+(lk?" lk":"")+'"><div class="aic'+((a.src==="retro"||a.src==="xbox"||a.src==="local")&&a.badge?" bd":"")+'">'+badge(a)+'</div><div class="ab"><b>'+esc(a.name)+'</b><em>'+esc(how)+'</em>'+
    '<small>'+esc(meta.join(" · "))+'</small>'+
    (own(a)?'<div class="ac"><button class="bt sm" data-act="tog" data-a="'+esc(a.id)+'">'+(lk?"Desbloquear":"Bloquear")+'</button><button class="bt sm dg" data-act="del" data-a="'+esc(a.id)+'">Excluir</button></div>':"")+'</div></div>'}
function paintGame(){
  var g=findGame(st.game);if(!g){closeGame(true);return}
  var s=stats(g),a=achOf(g).slice(),last=null,lk=links[g.id],players=lk&&lk.metaObj?lk.metaObj.players:0;
  a.forEach(function(x){if(x.unlocked&&(!last||x.ts>last.ts))last=x});
  $("#gtitle").textContent=g.name;
  var l=a;
  if(st.gtab==="unl")l=a.filter(function(x){return x.unlocked}).sort(function(x,y){return(y.ts||0)-(x.ts||0)});
  else if(st.gtab==="loc")l=a.filter(function(x){return !x.unlocked});
  else if(st.gtab==="rec")l=a.filter(function(x){return x.unlocked}).sort(function(x,y){return(y.ts||0)-(x.ts||0)}).slice(0,10);
  var h='<div class="ghead"><div class="gcov">'+cover(g)+'</div><div class="gmeta"><h2>'+esc(g.name)+'</h2><p>Plataforma: '+esc(platOf(g))+'</p><p>'+(s.total?s.pct+"% concluído":"Sem conquistas")+'</p><div class="gbar"><u style="width:'+s.pct+'%"></u></div></div></div>';
  h+=window.Retro?Retro.panel(g):"";
  h+=window.Xbox?Xbox.panel(g):"";
  h+='<div class="gstats"><div class="gst"><b>'+s.total+'</b><span>Total</span></div><div class="gst"><b>'+s.unl+'</b><span>Desbloqueadas</span></div><div class="gst"><b>'+(s.total-s.unl)+'</b><span>Bloqueadas</span></div></div>';
  h+='<div class="glast">Última conquista desbloqueada: '+(last?'<b>'+esc(last.name)+'</b> · '+fmt(last.ts):"nenhuma ainda")+'</div>';
  h+='<div class="gtabs" id="gtabs">';
  [["all","Todas"],["unl","Desbloqueadas"],["loc","Bloqueadas"],["rec","Recentes"]].forEach(function(t){h+='<button data-gt="'+t[0]+'"'+(st.gtab===t[0]?' class="on"':"")+'>'+t[1]+'</button>'});
  h+='</div>';
  if(!a.length)h+='<div class="aemp">Este jogo ainda não tem conquistas. Vincule-o ao RetroAchievements (jogos de emulador) ou crie conquistas personalizadas.</div>';
  else if(!l.length)h+='<div class="aemp">Nenhuma conquista neste filtro.</div>';
  else l.forEach(function(x){h+=achRow(x,players)});
  h+='<div style="max-width:720px;margin:12px auto 0"><button class="bt" id="gadd">Adicionar conquista personalizada</button></div>';
  var body=$("#gbody"),sc=body.scrollTop;
  body.innerHTML=h;body.scrollTop=sc}

/* ---- ações ---- */
function bindGame(){
  $("#gback").addEventListener("click",function(){closeGame()});
  $("#gbody").addEventListener("click",function(e){
    var t=e.target.closest("[data-gt]");
    if(t){st.gtab=t.dataset.gt;paintGame();return}
    var xb=e.target.closest("[data-xb]");if(xb){if(window.Xbox)Xbox.act(xb.dataset.xb,st.game);return}
    var ra=e.target.closest("[data-ra]");
    if(ra){if(window.Retro)Retro.act(ra.dataset.ra,st.game,findGame(st.game));return}
    if(e.target.closest("#gadd")){openAdd();return}
    var b=e.target.closest("[data-act]");if(!b)return;
    var a=(db[st.game]||[]).filter(function(x){return String(x.id)===b.dataset.a})[0];if(!a||!own(a))return;
    if(b.dataset.act==="tog"){toggleAch(st.game,a);paintGame();updChips();if(window.bpNotify!==false)toast(a.unlocked?"Conquista desbloqueada":"Conquista bloqueada")}
    else if(b.dataset.act==="del"){if(confirm("Excluir esta conquista?")){delAch(st.game,a);paintGame();updChips()}}})}
function openAdd(){
  $("#fa_name").value="";$("#fa_desc").value="";$("#fa_pts").value="";$("#fa_sec").checked=false;
  $("#asheet").classList.add("open")}
function bindAdd(){
  $("#fa_cancel").onclick=function(){$("#asheet").classList.remove("open")};
  $("#fa_save").onclick=function(){
    var n=$("#fa_name").value.trim();if(!n){toast("Dê um nome à conquista");return}
    var p=parseInt($("#fa_pts").value,10);
    addCustom(st.game,{name:n,desc:$("#fa_desc").value.trim(),pts:p>0?p:0,secret:$("#fa_sec").checked,unlocked:false,ts:null,src:"custom"});
    $("#asheet").classList.remove("open");paintGame();updChips();toast("Conquista criada")}}

window.Ach={render:render,refresh:refresh,closeGame:closeGame,back:function(){return closeGame()},openGame:function(id){loadDb();openGame(id)},statsFor:function(id){loadDb();var g=findGame(id);return g?stats(g):null}};
bindGame();bindAdd();
})();
EOF_FILE
cat > app/src/main/assets/js/settings.js <<'EOF_FILE'
/* Settings (Etapa 3): configurações reais, credenciais com teste de conexão, backup e fontes de conquistas. */
(function(){
"use strict";
var $=function(s){return document.querySelector(s)};
function esc(s){return String(s==null?"":s).replace(/[&<>"]/g,function(c){return{"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;"}[c]})}
function jparse(s){try{return JSON.parse(s)}catch(e){return null}}
function jget(k,d){var v=jparse(localStorage.getItem(k));return v==null?d:v}
function ls(k){try{return localStorage.getItem(k)||""}catch(e){return""}}
function lset(k,v){try{if(v)localStorage.setItem(k,v);else localStorage.removeItem(k)}catch(e){toast("Sem espaço para salvar")}}
function toast(m){var t=$("#toast");if(!t)return;t.textContent=m;t.classList.add("on");clearTimeout(toast.h);toast.h=setTimeout(function(){t.classList.remove("on")},2800)}
var hasN=function(){return !!window.Native};

/* ---- configurações ---- */
var DEF={lang:"pt-BR",accent:"auto",reduce:false,start:"home",hint:true,arrows:true,cardsize:"m",notify:true,autoread:false,autosync:false,interval:"60",
  readers:{json:true,jsonl:true,xml:true,ini:true,txt:true,log:true,sqlite:true,dat:false,bin:false},repo:"Afre456/launcher"};
var cfg=load();
function load(){var s=jget("bp_set",{});var c=Object.assign({},DEF,s);c.readers=Object.assign({},DEF.readers,s.readers||{});return c}
function save(){try{localStorage.setItem("bp_set",JSON.stringify(cfg))}catch(e){}}
var ACC={blue:"#1a9fff",green:"#4cd964",purple:"#7a3cff",pink:"#ff5fa2",orange:"#ff9f1a"};
function apply(){
  var b=document.body,r=document.documentElement;
  b.classList.toggle("reduce",!!cfg.reduce);window.bpReduce=!!cfg.reduce;
  b.classList.toggle("nohint",!cfg.hint);b.classList.toggle("noarrows",!cfg.arrows);
  if(cfg.accent!=="auto"&&ACC[cfg.accent]){window.bpAccent=ACC[cfg.accent];r.style.setProperty("--ac",ACC[cfg.accent])}
  else{window.bpAccent=null;if(window.bpRefreshAccent)window.bpRefreshAccent()}
  var S={s:"104px",l:"170px"};
  if(S[cfg.cardsize])r.style.setProperty("--csz",S[cfg.cardsize]);else r.style.removeProperty("--csz");
  window.bpNotify=!!cfg.notify;window.bpStart=cfg.start}
window.bpStart=cfg.start;
if(document.body)apply();else document.addEventListener("DOMContentLoaded",apply);

/* ---- rede (via ponte nativa) ---- */
var Net=(function(){var id=0,cb={};
  window.onHttp=function(i,st,body,err){var f=cb[i];if(f){delete cb[i];f({status:st,body:body,err:err})}};
  return{req:function(method,url,headers,body){return new Promise(function(res){
    if(!hasN()||!Native.request){res({status:0,body:"",err:"disponível só no app Android"});return}
    var i=++id;cb[i]=res;
    setTimeout(function(){if(cb[i]){delete cb[i];res({status:0,body:"",err:"tempo esgotado"})}},35000);
    Native.request(i,method,url,JSON.stringify(headers||{}),body||"")})}}})();
window.Net=Net;
function ok(m){return{ok:true,msg:m}}
function bad(m){return{ok:false,msg:m}}
function enc(s){return encodeURIComponent(s)}

/* ---- serviços de credenciais ---- */
var SVC=[
 {id:"sgdb",name:"SteamGridDB",use:"capas e fundos",fields:[["bp_key","Chave da API",true]],url:"https://www.steamgriddb.com/profile/preferences/api",
  how:["Entre em steamgriddb.com e faça login.","Abra Preferências e depois API.","Gere a chave e cole aqui."],
  test:function(){var k=ls("bp_key");if(!k)return Promise.resolve(bad("Cole a chave primeiro"));
    return Net.req("GET","https://www.steamgriddb.com/api/v2/search/autocomplete/zelda",{Authorization:"Bearer "+k}).then(function(r){
      if(r.err)return bad(r.err);if(r.status===401||r.status===403)return bad("Chave inválida (HTTP "+r.status+")");
      var j=jparse(r.body);return r.status===200&&j&&j.success!==false?ok("Conexão ok"):bad("Resposta inesperada (HTTP "+r.status+")")})}},
 {id:"twitch",name:"Twitch (IGDB)",use:"capas e fundos",fields:[["bp_tid","Client ID",false],["bp_tsec","Client Secret",true]],url:"https://dev.twitch.tv/console/apps/create",
  how:["Entre em dev.twitch.tv/console com sua conta Twitch (precisa de verificação em duas etapas).","Toque em Register Your Application, use qualquer nome, URL de redirecionamento http://localhost e categoria Application Integration.","Abra o app criado, copie o Client ID e gere um Client Secret com New Secret."],
  test:function(){var i=ls("bp_tid"),s=ls("bp_tsec");if(!i||!s)return Promise.resolve(bad("Preencha o Client ID e o Secret"));
    return Net.req("POST","https://id.twitch.tv/oauth2/token?client_id="+enc(i)+"&client_secret="+enc(s)+"&grant_type=client_credentials",{}).then(function(r){
      if(r.err)return bad(r.err);var j=jparse(r.body);
      if(r.status===200&&j&&j.access_token)return ok("Token obtido: IGDB liberado");
      return bad(r.status===400||r.status===401||r.status===403?"Client ID ou Secret inválido (HTTP "+r.status+")":"Falhou (HTTP "+r.status+")")})}},
 {id:"steam",name:"Steam",use:"biblioteca e conquistas (sincronização na etapa 6)",fields:[["bp_steamkey","Chave da Web API",true],["bp_steamid","SteamID64 (17 dígitos)",false]],url:"https://steamcommunity.com/dev/apikey",
  how:["Entre em steamcommunity.com/dev/apikey com sua conta Steam e gere a chave (o campo de domínio aceita qualquer nome).","O SteamID64 aparece em steamid.io ou no endereço do seu perfil.","Para ler conquistas, o perfil e os detalhes dos jogos precisam estar públicos. O app nunca pede sua senha."],
  test:function(){var k=ls("bp_steamkey"),id=ls("bp_steamid");if(!k||!id)return Promise.resolve(bad("Preencha a chave e o SteamID64"));
    return Net.req("GET","https://api.steampowered.com/ISteamUser/GetPlayerSummaries/v0002/?key="+enc(k)+"&steamids="+enc(id),{}).then(function(r){
      if(r.err)return bad(r.err);if(r.status===401||r.status===403)return bad("Chave inválida (HTTP "+r.status+")");
      var j=jparse(r.body),p=j&&j.response&&j.response.players&&j.response.players[0];
      if(r.status===200&&p)return ok("Perfil encontrado: "+(p.personaname||id));
      return bad(r.status===200?"SteamID64 não encontrado":"Falhou (HTTP "+r.status+")")})}},
 {id:"retro",name:"RetroAchievements",use:"conquistas de consoles clássicos e outras mídias",fields:[["bp_raus","Usuário",false],["bp_rakey","Chave da Web API",true]],url:"https://retroachievements.org/controlpanel.php",
  how:["Entre em retroachievements.org e abra as configurações da conta.","Na seção Keys, copie a Web API Key.","Informe seu usuário e a chave aqui. A chave é pessoal: não a compartilhe."],
  test:function(){var u=ls("bp_raus"),k=ls("bp_rakey");if(!u||!k)return Promise.resolve(bad("Preencha usuário e chave"));
    return Net.req("GET","https://retroachievements.org/API/API_GetUserProfile.php?u="+enc(u)+"&y="+enc(k),{}).then(function(r){
      if(r.err)return bad(r.err);if(r.status===401||r.status===403)return bad("Chave inválida (HTTP "+r.status+")");
      var j=jparse(r.body);
      if(r.status===200&&j&&j.User)return ok("Perfil encontrado: "+j.User+(typeof j.TotalPoints==="number"?" · "+j.TotalPoints+" pontos":""));
      return bad("Falhou (HTTP "+r.status+")")})}},
 {id:"vortex",name:"VORTEX Achievements (site)",use:"ports, jogos atuais e jogos de Android fora do RetroAchievements",fields:[["bp_vxurl","Endereço do site (https://...)",false],["bp_vxtok","Token de acesso (opcional por enquanto)",true,true]],url:"",
  how:["O site ainda não foi lançado: esta configuração fica pronta para quando ele sair.","Informe o endereço base e o token da sua conta.","O teste segue o contrato proposto no documento de integração (GET /api/v1/ping). Enquanto o site não implementar esse endereço, o teste vai falhar."],
  test:function(){var u=ls("bp_vxurl").replace(/\/+$/,""),t=ls("bp_vxtok");if(!u)return Promise.resolve(bad("Informe o endereço do site"));
    if(u.indexOf("https://")!==0)return Promise.resolve(bad("O endereço precisa começar com https://"));
    return Net.req("GET",u+"/api/v1/ping",t?{Authorization:"Bearer "+t}:{}).then(function(r){
      if(r.err)return bad(r.err);var j=jparse(r.body);
      if(r.status===200&&j&&j.ok===true)return ok("Conectado"+(j.name?": "+j.name:"")+(j.version?" "+j.version:""));
      return bad("O site respondeu HTTP "+r.status+" sem o formato esperado")})}}];
SVC.push({id:"xbox",name:"Xbox (OpenXBL)",use:"conquistas de jogos Xbox, por um serviço de terceiros (experimental)",fields:[["bp_xblkey","Chave de API do OpenXBL",true]],url:"https://xbl.io/",
  how:["Entre em xbl.io e faça login com a conta Microsoft do seu Xbox (o login acontece na página da Microsoft; o VORTEX nunca vê sua senha).","No seu perfil do xbl.io, crie uma chave de API e cole aqui.","Só entram jogos que estão no seu histórico do Xbox, com o mesmo nome do jogo na biblioteca. Este módulo é experimental."],
  test:function(){var k=ls("bp_xblkey");if(!k)return Promise.resolve(bad("Cole a chave primeiro"));
    return Net.req("GET","https://xbl.io/api/v2/account",{"X-Authorization":k,"Accept":"application/json"}).then(function(r){
      if(r.err)return bad(r.err);if(r.status===401||r.status===403)return bad("Chave inválida (HTTP "+r.status+")");
      var j=jparse(r.body);if(r.status!==200||j==null)return bad("O OpenXBL respondeu HTTP "+r.status);
      var m=String(r.body).match(/"Gamertag"\s*,\s*"value"\s*:\s*"([^"]+)"|"id"\s*:\s*"Gamertag"\s*,\s*"value"\s*:\s*"([^"]+)"/);
      return ok("Conectado"+(m?": "+(m[1]||m[2]):""))})}});
var CRED=[];SVC.forEach(function(s){s.fields.forEach(function(f){CRED.push(f[0])})});
function configured(s){return s.fields.every(function(f){return f[3]||!!ls(f[0])})}
function tests(){return jget("bp_tests",{})}
function status(s){var t=tests()[s.id];
  if(t&&configured(s))return t.ok?{c:"ok",t:"Conexão ok"}:{c:"",t:"Falhou no último teste"};
  return configured(s)?{c:"",t:"Configurada (não testada)"}:{c:"",t:"Não configurada"}}

/* ---- fontes de conquistas ---- */
function sources(){
  var rs=status(SVC[3]),st=status(SVC[2]),vx=status(SVC[4]),xb=status(SVC[5]);
  return[
   {n:"Conquistas personalizadas",d:"Criadas por você dentro do VORTEX.",t:"Ativa",c:"ok"},
   {n:"RetroAchievements",d:"Conquistas de consoles clássicos e outras mídias.",t:rs.t,c:rs.c,s:"Sincroniza os jogos de emulador vinculados na página do jogo",go:"retro"},
   {n:"Steam",d:"Biblioteca e conquistas pela API oficial.",t:st.t,c:st.c,s:"Sincronização: pendente · etapa 6",go:"steam"},
   {n:"VORTEX Achievements (site)",d:"Ports, jogos atuais e Android que não estão no RetroAchievements.",t:vx.t,c:vx.c,s:"Aguardando o lançamento do site; configuração pronta",go:"vortex"},
   {n:"Leitor local do software VORTEX",d:"Lê os arquivos de conquistas do seu projeto na pasta escolhida (somente leitura).",t:(hasN()&&Native.dirName&&Native.dirName("ach"))?"Pasta definida":"Sem pasta",c:(hasN()&&Native.dirName&&Native.dirName("ach"))?"ok":"",s:"Formatos: JSON (vortex.achievements/1) e JSONL (vortex.unlock/1)"},
   {n:"Xbox (OpenXBL)",d:"Conquistas e Gamerscore de jogos Xbox, por um serviço de terceiros (experimental).",t:xb.t,c:xb.c,s:"Sincroniza os jogos com o mesmo nome do seu histórico do Xbox",go:"xbox"},
   {n:"PlayStation (troféus)",d:"A Sony não oferece API pública. O único caminho da comunidade usa o token NPSSO, que equivale à sua senha.",t:"Não implementado",c:"",s:"Aguardando a sua decisão sobre o método"},
   {n:"Hydra",d:"Importação somente leitura.",t:"Pendente",c:"",s:"Etapa 8, depois de pesquisar o formato"}]}

/* ---- util de interface ---- */
var open={};
function sec(id,title,summary,body){return'<div class="cd st-sec'+(open[id]?" open":"")+'" data-id="'+id+'"><button class="st-h" data-sec="'+id+'"><span><b>'+title+'</b><small>'+summary+'</small></span><i></i></button><div class="st-b">'+body+'</div></div>'}
function tag(t,c){return'<span class="tag'+(c==="ok"?" ok":"")+'">'+esc(t)+'</span>'}
function pend(n){return tag("Pendente · etapa "+n)}
function row(label,ctrl,hint){return'<div class="rw"><span>'+label+(hint?'<small class="hn">'+hint+'</small>':"")+'</span>'+ctrl+'</div>'}
function tog(key,val,label,hint){return'<label class="rw"><span>'+label+(hint?'<small class="hn">'+hint+'</small>':"")+'</span><input type="checkbox" class="tg" data-set="'+key+'"'+(val?" checked":"")+'></label>'}
function sel(key,val,opts){var h='<select class="sel2" data-set="'+key+'">';opts.forEach(function(o){h+='<option value="'+o[0]+'"'+(String(val)===o[0]?" selected":"")+'>'+o[1]+'</option>'});return h+'</select>'}
function kb(n){return n>1048576?(n/1048576).toFixed(1)+" MB":Math.max(1,Math.round(n/1024))+" KB"}
function lsBytes(){var n=0;try{for(var i=0;i<localStorage.length;i++){var k=localStorage.key(i);n+=(k.length+(localStorage.getItem(k)||"").length)*2}}catch(e){}return n}
function gamesArr(){return jget("bp_games",[])}
var info={img:{imgCount:0,imgBytes:0},apps:null};
function loadInfo(){
  try{if(hasN()&&Native.storageInfo)info.img=jparse(Native.storageInfo())||info.img}catch(e){}
  try{info.apps=hasN()&&Native.installedPkgs?jparse(Native.installedPkgs()).length:null}catch(e){info.apps=null}}

/* ---- seções ---- */
function secGeral(){
  var sw='<div class="swatches"><button class="auto'+(cfg.accent==="auto"?" on":"")+'" data-acc="auto" aria-label="Automática"></button>';
  Object.keys(ACC).forEach(function(k){sw+='<button class="'+(cfg.accent===k?"on":"")+'" style="background:'+ACC[k]+'" data-acc="'+k+'" aria-label="'+k+'"></button>'});
  sw+='</div>';
  var b=row("Idioma",sel("lang",cfg.lang,[["pt-BR","Português (Brasil)"]]),"Outros idiomas: pendente")+
   row("Cor de destaque",sw,"Automática usa a cor de cada jogo")+
   tog("fx",window.bpFx!==false,"Partículas animadas")+
   tog("reduce",cfg.reduce,"Reduzir animações","Menos movimento nas transições")+
   row("Abrir o app em",sel("start",cfg.start,[["home","Home"],["achievements","Achievements"],["settings","Settings"]]))+
   tog("hint",cfg.hint,"Mostrar dica de gestos na Home")+
   tog("arrows",cfg.arrows,"Botões laterais ‹ › na Home")+
   row("Tamanho dos cards de Achievements",sel("cardsize",cfg.cardsize,[["s","Pequeno"],["m","Médio"],["l","Grande"]]));
  return sec("geral","Geral","Idioma, cor, animações, inicialização e interface",b)}
function secConq(){
  var folder=hasN()&&Native.dirName?Native.dirName("ach"):"",ls0=window.DB&&DB.available?DB.kvGet("local:summary")||"":"";
  var b=tog("autoread",cfg.autoread,"Leitura automática dos arquivos","Lê a pasta de conquistas locais sempre que você abre Achievements")+
   row("Pasta de conquistas locais",tag(folder||"Não definida",folder?"ok":""),"Escolha em Jogos e armazenamento")+
   row("Ler os arquivos agora",'<button class="bt sm" data-act="local-read" style="margin:0">Ler agora</button>',"Valida cada arquivo antes de importar e nunca altera os originais")+'<div class="st-msg" id="local-msg">'+esc(ls0)+'</div>'+
   tog("autosync",cfg.autosync,"Sincronização automática","Pendente · etapa 7")+
   row("Intervalo de sincronização",sel("interval",cfg.interval,[["15","15 minutos"],["30","30 minutos"],["60","1 hora"],["180","3 horas"],["360","6 horas"],["1440","1 vez ao dia"]]),"Pendente · etapa 7")+
   row("Identificar e sincronizar (RetroAchievements e Xbox)",'<button class="bt sm" data-act="sync-all" style="margin:0">Executar agora</button>',"Procura todos os jogos de emulador compatíveis e atualiza as conquistas")+'<div class="st-msg" id="sync-msg"></div>'+
   '<div class="rw" style="border:0;padding-bottom:0"><span><b>Leitores</b><small class="hn">JSON e JSONL seguem o contrato do VORTEX Achievements (veja o documento de integração). Os outros formatos só entram depois de documentados e validados.</small></span></div>';
  [["json","JSON (vortex.achievements/1)"],["jsonl","JSONL (vortex.unlock/1)"]].forEach(function(r){
    b+='<label class="rw"><span>'+r[1]+'</span><input type="checkbox" class="tg" data-reader="'+r[0]+'"'+(cfg.readers[r[0]]?" checked":"")+'></label>'});
  [["xml","XML"],["ini","INI"],["txt","TXT"],["log","LOG"],["sqlite","SQLite"],["dat","DAT"],["bin","BIN"]].forEach(function(r){b+=row(r[1],tag("Pendente · formato por documentar"))});
  return sec("conq","Conquistas","Leitura, sincronização e leitores",b)}

function secContas(){
  var b='<p class="mu">Fontes de conquistas do VORTEX. Nenhuma conquista é inventada: cada uma mostra a origem.</p>';
  sources().forEach(function(s){b+='<div class="sub"><h4><span>'+esc(s.n)+'</span>'+tag(s.t,s.c)+'</h4><div class="mu">'+esc(s.d)+(s.s?"<br>"+esc(s.s):"")+'</div>'+(s.go?'<div class="btrow" style="margin-top:8px"><button class="bt ghost sm" data-go="'+s.go+'" style="margin:0">Configurar</button></div>':"")+'</div>'});
  b+='<p class="mu" style="margin-top:12px">Outras plataformas: chegam pelo RetroAchievements e pelo site VORTEX Achievements.</p>';
  var n=sources().filter(function(s){return s.c==="ok"}).length;
  return sec("contas","Contas e integrações",n+" fonte(s) ativa(s)",b)}
function secApis(){
  var t=tests(),b='<p class="mu">As chaves ficam só neste aparelho. Toque em Testar conexão para confirmar.</p>';
  SVC.forEach(function(s){
    var st=status(s),res=t[s.id];
    b+='<div class="sub" id="svc-'+s.id+'"><h4><span>'+esc(s.name)+'</span>'+tag(st.t,st.c)+'</h4><div class="mu">Usado para: '+esc(s.use)+'</div>';
    s.fields.forEach(function(f){
      b+='<label>'+esc(f[1])+'</label><div class="fr"><input type="'+(f[2]?"password":(f[0]==="bp_vxurl"?"url":"text"))+'" data-field="'+f[0]+'" value="'+esc(ls(f[0]))+'" autocomplete="off" autocapitalize="off" spellcheck="false">'+(f[2]?'<button data-pw="'+f[0]+'">Mostrar</button>':"")+'</div>'});
    b+='<div class="btrow" style="margin-top:10px"><button class="bt sm" data-test="'+s.id+'" style="margin:0">Testar conexão</button>'+(s.url?'<button class="bt ghost sm" data-url="'+esc(s.url)+'" style="margin:0">Abrir página</button>':"")+'</div>';
    b+='<div class="st-msg" id="msg-'+s.id+'">'+(res&&configured(s)?(res.ok?"Último teste: ok":"Último teste: "+esc(res.msg))+" · "+new Date(res.ts).toLocaleString("pt-BR"):"")+'</div>';
    b+='<details><summary>Como obter</summary><ol>'+s.how.map(function(x){return"<li>"+esc(x)+"</li>"}).join("")+'</ol></details></div>'});
  var c=SVC.filter(configured).length;
  return sec("apis","APIs e credenciais",c+" de "+SVC.length+" configuradas",b)}
function dbRows(){
  var i=window.DB&&DB.available?DB.info():null;
  if(!i)return row("Banco de dados",tag("Indisponível"),"Funciona só no app Android");
  return row("Banco de dados (SQLite)",tag("Ativo · "+kb(i.bytes||0),"ok"),(i.games||0)+" jogos · "+(i.achievements||0)+" conquistas · "+(i.links||0)+" vínculos · "+(i.history||0)+" no histórico")+
    row("Cache do RetroAchievements",'<button class="bt ghost sm" data-act="clear-ra" style="margin:0">Limpar</button>',"Listas de jogos e consoles baixadas")}
function secJogos(){
  var g=gamesArr(),com=g.filter(function(x){return x.cover}).length,fav=g.filter(function(x){return x.fav}).length;
  var roms=hasN()&&Native.folderName?Native.folderName():"",ach=hasN()&&Native.dirName?Native.dirName("ach"):"";
  var b=row("Pasta de ROMs",tag(roms||"Não definida",roms?"ok":""))+'<div class="btrow"><button class="bt ghost sm" data-act="folder-roms" style="margin:0 0 8px">Escolher pasta de ROMs</button></div>'+
   row("Pasta de conquistas locais",tag(ach||"Não definida",ach?"ok":""),"Lida pelo leitor local, só para leitura")+'<div class="btrow"><button class="bt ghost sm" data-act="dir-ach" style="margin:0 0 8px">Escolher pasta de conquistas</button></div>'+
   row("Apps de jogos instalados detectados",info.apps==null?tag("Indisponível"):'<b>'+info.apps+'</b>',"Apps com ícone de abrir no aparelho")+
   '<div class="btrow"><button class="bt sm" data-act="import-apps" style="margin:0">Importar apps e buscar capas</button><button class="bt ghost sm" data-act="rescan" style="margin:0">Atualizar contagem</button></div>'+
   '<div style="height:10px"></div>'+row("Jogos na biblioteca","<b>"+g.length+"</b>")+row("Com capa",'<b>'+com+'</b>')+row("Favoritos","<b>"+fav+"</b>")+
   dbRows()+
   row("Dados em uso",'<b>'+kb(lsBytes())+'</b>',"Configurações, biblioteca e conquistas")+
   row("Imagens salvas",'<b>'+info.img.imgCount+" · "+kb(info.img.imgBytes||0)+'</b>')+
   '<div class="btrow"><button class="bt ghost sm" data-act="clear-imgs" style="margin:0">Limpar imagens salvas</button></div>';
  return sec("jogos","Jogos e armazenamento",g.length+" jogo(s) · "+info.img.imgCount+" imagem(ns)",b)}
function secNotif(){
  var b=tog("notify",cfg.notify,"Avisos dentro do app","Mostra uma mensagem ao desbloquear ou bloquear uma conquista")+
   row("Notificações do sistema",pend(7),"Desbloqueios, sincronizações e alertas")+
   row("Alertas de sincronização",pend(7));
  return sec("notif","Notificações","Avisos do app e do sistema",b)}
function secPriv(){
  var roms=hasN()&&Native.folderName?Native.folderName():"",ach=hasN()&&Native.dirName?Native.dirName("ach"):"";
  var b='<p class="mu">Credenciais nunca são enviadas a ninguém além do serviço que você configurou.</p>'+
   row("Ver apps instalados",tag("Declarada","ok"),"Necessária para importar e abrir jogos")+
   row("Acesso à internet",tag("Declarada","ok"),"Buscas de capas e testes de conexão")+
   row("Pasta de ROMs",tag(roms||"Sem acesso",roms?"ok":""))+row("Pasta de conquistas",tag(ach||"Sem acesso",ach?"ok":""))+
   '<div class="sub"><h4>Backup e exportação</h4><div class="mu">Salva biblioteca, conquistas personalizadas e configurações em um arquivo. As imagens baixadas não vão no arquivo: use Buscar capas depois de restaurar.</div>'+
   '<label class="rw" style="margin-top:6px"><span>Incluir chaves e credenciais no arquivo</span><input type="checkbox" class="tg" id="bk-cred"></label>'+
   '<div class="btrow" style="margin-top:8px"><button class="bt sm" data-act="export" style="margin:0">Exportar backup</button><button class="bt ghost sm" data-act="restore" style="margin:0">Restaurar backup</button></div><div class="st-msg" id="bk-msg"></div></div>'+
   '<div class="sub"><h4>Dados locais</h4><div class="btrow"><button class="bt ghost sm dg" data-act="wipe-creds" style="margin:0">Apagar credenciais salvas</button><button class="bt dg sm" data-act="wipe-all" style="margin:0">Apagar todos os dados</button></div></div>';
  return sec("priv","Privacidade e segurança","Permissões, dados locais, backup e exportação",b)}
function secSobre(){
  var b=row("Aplicativo","<b>VORTEX</b>")+row("Versão","<b>"+esc(window.bpVer||"")+"</b>")+row("Etapa atual","5 de 8 · leitor local de conquistas")+
   '<div class="sub"><h4>Atualizações</h4><div class="mu">As atualizações chegam pelos Releases do GitHub. Instale o APK novo por cima do atual.</div><label>Repositório (usuário/nome)</label><input type="text" data-repo="1" value="'+esc(cfg.repo)+'" autocapitalize="off" spellcheck="false"><div class="btrow" style="margin-top:10px"><button class="bt sm" data-act="releases" style="margin:0">Abrir página de Releases</button></div></div>'+
   '<div class="sub"><h4>Créditos</h4><div class="mu">Capas e fundos: SteamGridDB e IGDB (Twitch). Conquistas de consoles clássicos: RetroAchievements. As imagens e os dados pertencem aos seus respectivos donos.</div></div>'+
   '<div class="sub"><h4>Licenças</h4><div class="mu">O VORTEX não inclui bibliotecas de terceiros. Os ícones do menu usam o conjunto Material Icons (Apache 2.0).</div></div>';
  return sec("sobre","Sobre","Versão, créditos, licenças e atualizações",b)}

function render(){
  var host=$("#set-body");if(!host)return;
  var sc=host.scrollTop;loadInfo();
  host.innerHTML=secGeral()+secConq()+secContas()+secApis()+secJogos()+secNotif()+secPriv()+secSobre();
  host.scrollTop=sc}

/* ---- ações ---- */
function openSec(id){open[id]=true;render();var e=document.querySelector('.st-sec[data-id="'+id+'"]');if(e)e.scrollIntoView({block:"start"})}
function exportData(incl){
  var g=gamesArr().map(function(x){var c=Object.assign({},x);["cover","bg","bgL","bgP"].forEach(function(k){if(typeof c[k]==="string"&&c[k].indexOf("file://")===0)c[k]=""});return c});
  var o={app:"VORTEX",schema:1,version:window.bpVer||"",exportedAt:new Date().toISOString(),games:g,achievements:jget("bp_ach",{}),settings:cfg,ui:jget("bp_achui",{}),db:(window.DB&&DB.available?DB.exportData():null)};
  if(incl){o.credentials={};CRED.forEach(function(k){var v=ls(k);if(v)o.credentials[k]=v})}
  return JSON.stringify(o,null,1)}
function restore(txt){
  var o=jparse(txt);if(!o||o.app!=="VORTEX"||!Array.isArray(o.games)){toast("Arquivo de backup inválido");return}
  if(!confirm("Restaurar "+o.games.length+" jogo(s)? Isso substitui a biblioteca, as conquistas e as configurações atuais."))return;
  lset("bp_games",JSON.stringify(o.games));
  if(o.achievements)lset("bp_ach",JSON.stringify(o.achievements));
  if(o.settings)lset("bp_set",JSON.stringify(o.settings));
  if(o.ui)lset("bp_achui",JSON.stringify(o.ui));
  if(window.DB&&DB.available){DB.syncGames(o.games);if(o.db)DB.importData(o.db)}
  if(o.credentials)Object.keys(o.credentials).forEach(function(k){if(CRED.indexOf(k)>-1)lset(k,String(o.credentials[k]))});
  toast("Backup restaurado");setTimeout(function(){location.reload()},700)}
window.onSaved=function(okk,err){var m=$("#bk-msg");var t=okk?"Backup salvo.":"Não foi possível salvar: "+err;if(m)m.textContent=t;toast(t)};
window.onOpened=function(name,txt,err){if(err){toast(err==="cancelado"?"Cancelado":"Falha ao ler: "+err);return}restore(txt)};
window.onDir=function(tag){toast("Pasta salva");render()};
document.addEventListener("folderchange",function(){render()});

var host=$("#set-body");
host.addEventListener("click",function(e){
  var t=e.target.closest("button");if(!t)return;
  if(t.dataset.sec){var id=t.dataset.sec;open[id]=!open[id];t.parentNode.classList.toggle("open",!!open[id]);return}
  if(t.dataset.acc){cfg.accent=t.dataset.acc;save();apply();render();return}
  if(t.dataset.go){openSec("apis");var s=document.getElementById("svc-"+t.dataset.go);if(s)s.scrollIntoView({block:"center"});return}
  if(t.dataset.pw){var i=host.querySelector('input[data-field="'+t.dataset.pw+'"]');if(i){var sh=i.type==="password";i.type=sh?"text":"password";t.textContent=sh?"Ocultar":"Mostrar"}return}
  if(t.dataset.url){if(hasN()&&Native.openUrl&&Native.openUrl(t.dataset.url))return;toast("Não foi possível abrir o navegador");return}
  if(t.dataset.test){
    var s=SVC.filter(function(x){return x.id===t.dataset.test})[0],m=document.getElementById("msg-"+s.id);
    t.disabled=true;if(m)m.textContent="Testando…";
    s.test().then(function(r){var all=tests();all[s.id]={ok:r.ok,msg:r.msg,ts:Date.now()};lset("bp_tests",JSON.stringify(all));
      render();var mm=document.getElementById("msg-"+s.id);if(mm)mm.textContent=(r.ok?"✓ ":"✕ ")+r.msg;toast((r.ok?"Conexão ok: ":"Falhou: ")+r.msg)});
    return}
  var a=t.dataset.act;if(!a)return;
  if(a==="folder-roms"){if(hasN()&&Native.pickFolder){window.bpFolderCtx="settings";Native.pickFolder()}else toast("Disponível só no app Android")}
  else if(a==="dir-ach"){if(hasN()&&Native.pickDir)Native.pickDir("ach");else toast("Disponível só no app Android")}
  else if(a==="import-apps"){var mn=$("#mn");if(mn)mn.click()}
  else if(a==="rescan"){render();toast("Contagem atualizada")}
  else if(a==="clear-imgs"){if(confirm("Apagar as imagens baixadas? As capas e os fundos voltam ao padrão até você buscar de novo.")){var n=0;try{n=Native.clearImages()}catch(x){}
    var g=gamesArr();g.forEach(function(x){["cover","bg","bgL","bgP"].forEach(function(k){if(typeof x[k]==="string"&&x[k].indexOf("file://")===0)x[k]=""})});lset("bp_games",JSON.stringify(g));toast(n+" imagem(ns) apagada(s)");render()}}
  else if(a==="export"){var inc=!!(document.getElementById("bk-cred")||{}).checked;
    if(hasN()&&Native.saveFile)Native.saveFile("vortex-backup-"+new Date().toISOString().slice(0,10)+".json","application/json",exportData(inc));else toast("Disponível só no app Android")}
  else if(a==="restore"){if(hasN()&&Native.openFile)Native.openFile();else toast("Disponível só no app Android")}
  else if(a==="wipe-creds"){if(confirm("Apagar todas as chaves e credenciais salvas neste aparelho?")){CRED.concat(["bp_tests"]).forEach(function(k){lset(k,"")});toast("Credenciais apagadas");render()}}
  else if(a==="wipe-all"){if(confirm("Apagar TODOS os dados do VORTEX (biblioteca, conquistas, configurações, chaves e imagens)? Isso não pode ser desfeito.")){try{Native.clearImages()}catch(x){}if(window.DB&&DB.available)["games","achievements","links","history","sync_runs","cache","kv"].forEach(function(t){DB.x("DELETE FROM "+t)});try{localStorage.clear()}catch(x){}location.reload()}}
  else if(a==="sync-all"){var sm=document.getElementById("sync-msg");if(window.Retro)Retro.autoAll({force:true,onMsg:function(m){if(sm)sm.textContent=m}}).then(function(r){return window.Xbox?Xbox.autoAll({force:true,onMsg:function(m){if(sm)sm.textContent=m}}).then(function(){return r}):r}).then(function(r){var s=window.DB&&DB.available?DB.kvGet("ra:summary"):"";if(sm&&s&&r&&!r.skip)sm.textContent=s;if(sm&&r&&r.skip==="config")sm.textContent="Configure o RetroAchievements em APIs e credenciais."});else toast("Indisponível")}
  else if(a==="local-read"){var lm=document.getElementById("local-msg");if(!window.Local){toast("Indisponível");return}
    Local.scan({force:true,onMsg:function(m){if(lm)lm.textContent=m}}).then(function(r){if(r&&r.skip==="folder"&&lm)lm.textContent="Escolha a pasta de conquistas em Jogos e armazenamento.";else if(r&&r.skip==="app"&&lm)lm.textContent="Disponível só no app Android.";else if(lm){var i=Local.summary().ignored;lm.textContent=Local.summary().text+(i.length?" | Ignorados: "+i.slice(0,3).join("; "):"")}})}
  else if(a==="clear-ra"){if(window.DB&&DB.available){DB.x("DELETE FROM cache WHERE key LIKE 'ra:%'");toast("Cache limpo");render()}}
  else if(a==="releases"){var u="https://github.com/"+(cfg.repo||"").replace(/^\/+|\/+$/g,"")+"/releases";if(hasN()&&Native.openUrl&&Native.openUrl(u))return;toast("Não foi possível abrir o navegador")}});
host.addEventListener("change",function(e){
  var t=e.target;
  if(t.dataset.set){var k=t.dataset.set,v=t.type==="checkbox"?t.checked:t.value;
    if(k==="fx"){window.bpFx=v;lset("bp_fx",v?"1":"0")}else{cfg[k]=v;save();apply()}return}
  if(t.dataset.reader){cfg.readers[t.dataset.reader]=t.checked;save();return}
  if(t.dataset.field){lset(t.dataset.field,t.value.trim());render();return}
  if(t.dataset.repo){cfg.repo=t.value.trim();save()}});

window.Settings={render:render,apply:apply};
})();
EOF_FILE
cat > app/src/main/assets/js/retro.js <<'EOF_FILE'
/* RetroAchievements (Etapa 4/6): identifica o jogo, descobre o console pelo emulador, guarda o vínculo e sincroniza as conquistas.
   Usa a API oficial (API_GetConsoleIDs, API_GetGameList, API_GetGameInfoAndUserProgress) com usuário e Web API Key. */
(function(){
"use strict";
var $=function(s){return document.querySelector(s)};
function esc(s){return String(s==null?"":s).replace(/[&<>"]/g,function(c){return{"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;"}[c]})}
function jparse(s){try{return JSON.parse(s)}catch(e){return null}}
function ls(k){try{return localStorage.getItem(k)||""}catch(e){return""}}
function toast(m){var t=$("#toast");if(!t)return;t.textContent=m;t.classList.add("on");clearTimeout(toast.h);toast.h=setTimeout(function(){t.classList.remove("on")},3000)}
var API="https://retroachievements.org/API/",MEDIA="https://media.retroachievements.org",DAY=86400000;
function enc(s){return encodeURIComponent(s)}
function hasDb(){return !!(window.DB&&DB.available)}
function cred(){return{u:ls("bp_raus"),k:ls("bp_rakey")}}
function configured(){var c=cred();return !!(c.u&&c.k)}
function pick(o){for(var i=1;i<arguments.length;i++){var v=o[arguments[i]];if(v!==undefined&&v!==null)return v}return undefined}
function num(v){var n=Number(v);return isNaN(n)?0:n}
function ts(s){if(!s)return null;var t=Date.parse(String(s).replace(" ","T")+"Z");return isNaN(t)?null:t}
function iconUrl(p){return p?MEDIA+(String(p).charAt(0)==="/"?"":"/")+p:""}
function badgeUrl(badge,unlocked){return badge?MEDIA+"/Badge/"+badge+(unlocked?"":"_lock")+".png":""}

function call(file,params){
  var c=cred();
  if(!c.u||!c.k)return Promise.resolve({err:"Configure o RetroAchievements em Settings → APIs e credenciais"});
  if(!window.Net)return Promise.resolve({err:"Rede indisponível"});
  var p=Object.assign({z:c.u},params||{}),qs=Object.keys(p).map(function(k){return k+"="+enc(p[k])}).join("&");
  return Net.req("GET",API+file+"?"+qs+"&y="+enc(c.k),{Accept:"application/json"}).then(function(r){
    if(r.err)return{err:r.err};
    if(r.status===401||r.status===403)return{err:"Chave do RetroAchievements inválida (HTTP "+r.status+")"};
    if(r.status!==200)return{err:"O RetroAchievements respondeu HTTP "+r.status+(r.body?": "+String(r.body).replace(/\s+/g," ").slice(0,100):"")};
    var j=jparse(r.body);
    if(j==null)return{err:"Resposta inesperada do RetroAchievements (não veio em JSON)"};
    var em=(j&&typeof j==="object"&&!Array.isArray(j))?(j.Error||j.error||((j.message&&!j.Achievements&&!j.ID)?j.message:"")):"";
    if(em)return{err:"RetroAchievements: "+String(em).slice(0,120)};
    return{data:j}})}

/* ---- consoles: reconhecimento pelo emulador e pela extensão do arquivo ---- */
var CN={ps1:["PlayStation"],ps2:["PlayStation 2"],psp:["PlayStation Portable","PSP"],dc:["Dreamcast"],arcade:["Arcade"],gc:["GameCube"],wii:["Wii"],n64:["Nintendo 64"],
  gba:["Game Boy Advance"],gbc:["Game Boy Color"],gb:["Game Boy"],nes:["NES/Famicom","NES"],snes:["SNES/Super Famicom","SNES"],md:["Genesis/Mega Drive","Mega Drive"],
  sms:["Master System"],gg:["Game Gear"],sat:["Sega Saturn","Saturn"],scd:["Sega CD","Mega CD"],pce:["PC Engine/TurboGrafx-16","PC Engine"],nds:["Nintendo DS"],a26:["Atari 2600"]};
var LABEL={ps1:"PlayStation",ps2:"PlayStation 2",psp:"PSP",dc:"Dreamcast",arcade:"Arcade",gc:"GameCube",wii:"Wii",n64:"Nintendo 64",gba:"Game Boy Advance",gbc:"Game Boy Color",gb:"Game Boy",nes:"NES",snes:"SNES",md:"Mega Drive",sms:"Master System",gg:"Game Gear",sat:"Saturn",scd:"Sega CD",pce:"PC Engine",nds:"Nintendo DS",a26:"Atari 2600"};
var EMUS=[
  [/yuzu|eden|citron|suyu|sudachi|torzu|kenji|skyline/,[],"emulador de Switch",true],
  [/ppsspp/,["psp"],"PPSSPP"],
  [/aethersx2|nethersx2|armsx2|pcsx2/,["ps2"],"emulador de PS2"],
  [/duckstation|epsxe|fpse|pcsx/,["ps1"],"DuckStation"],
  [/flycast|redream|reicast|dreamcast/,["dc","arcade"],"Flycast"],
  [/dolphin/,["gc","wii"],"Dolphin"],
  [/mupen|m64plus/,["n64"],"emulador de N64"],
  [/mgba|vba|myboy/,["gba"],"emulador de GBA"],
  [/melonds|drastic|desmume/,["nds"],"emulador de DS"],
  [/snes9x|snesdroid/,["snes"],"Snes9x"],
  [/fceux|nestopia|nesemu/,["nes"],"emulador de NES"],
  [/retroarch/,[],"RetroArch"]];
var EXT={gba:"gba",gbc:"gbc",gb:"gb",nes:"nes",sfc:"snes",smc:"snes",md:"md",gen:"md",smd:"md",n64:"n64",z64:"n64",v64:"n64",pce:"pce",sms:"sms",gg:"gg",a26:"a26",nds:"nds",gdi:"dc",cdi:"dc",cso:"psp",pbp:"psp",zip:"arcade"};
function detect(g){
  var pk=String(g.emu&&g.emu.pkg||"").toLowerCase(),rom=String(g.rom&&g.rom.name||"").toLowerCase(),m=rom.match(/\.([a-z0-9]+)$/),ext=m?m[1]:"";
  var keys=[],who="",na=false;
  for(var i=0;i<EMUS.length;i++){if(EMUS[i][0].test(pk)){keys=EMUS[i][1].slice();who=EMUS[i][2];na=!!EMUS[i][3];break}}
  if(g.emu&&g.emu.preset==="ppsspp"&&!keys.length){keys=["psp"];who="PPSSPP"}
  var ek=EXT[ext];
  if(ek&&(!keys.length||keys.indexOf(ek)>-1))keys=[ek];
  return{keys:keys,who:who||"emulador",ext:ext,na:na}}
function norm(s){return String(s||"").toLowerCase().normalize("NFD").replace(/[\u0300-\u036f]/g,"").replace(/\[[^\]]*\]|\([^)]*\)/g," ").replace(/&/g," and ").replace(/[^a-z0-9]+/g," ").replace(/\bversus\b/g,"vs").replace(/\bthe\b/g," ").replace(/\s+/g," ").trim()}
function toks(s){return norm(s).split(" ").filter(Boolean)}
function score(q,t){
  var A=toks(q),B=toks(t);if(!A.length||!B.length)return 0;
  if(A.join(" ")===B.join(" "))return 1;
  var sb={};B.forEach(function(x){sb[x]=1});
  var inter=A.filter(function(x){return sb[x]}).length,jac=inter/(A.length+B.length-inter),sub=inter===A.length?0.7+0.3*(A.length/B.length):0,s=Math.max(jac,sub);
  if(/^~/.test(t)||/\[subset/i.test(t))s*=0.7;
  return s}
function cleanName(g){
  var n=g.name||"";if(/^exemplo:/i.test(n))n=n.replace(/^exemplo:\s*/i,"");
  if(!n&&g.rom&&g.rom.name)n=g.rom.name.replace(/\.[a-z0-9]+$/i,"");
  return n}

/* ---- dados do RetroAchievements (com cache no banco) ---- */
function consoles(){
  var c=hasDb()?DB.cacheGet("ra:consoles",30*DAY):null;if(c)return Promise.resolve(c);
  return call("API_GetConsoleIDs.php",{}).then(function(r){
    if(r.err)return[];
    var l=(Array.isArray(r.data)?r.data:[]).filter(function(x){return pick(x,"IsGameSystem")!==false}).map(function(x){return{id:num(pick(x,"ID","id")),name:String(pick(x,"Name","name")||"")}}).filter(function(x){return x.id&&x.name});
    if(l.length&&hasDb())DB.cacheSet("ra:consoles",l);
    return l})}
function resolveIds(keys,list){
  var ids=[];
  keys.forEach(function(k){
    var cands=(CN[k]||[]).map(norm),hit=list.filter(function(c){return cands.indexOf(norm(c.name))>-1})[0];
    if(!hit)hit=list.filter(function(c){var n=norm(c.name);return cands.some(function(x){return n.indexOf(x)===0&&n.length-x.length<=6})})[0];
    if(hit&&ids.indexOf(hit.id)<0)ids.push(hit.id)});
  return ids}
function gameList(cid){
  var key="ra:games:"+cid,c=hasDb()?DB.cacheGet(key,7*DAY):null;if(c)return Promise.resolve(c);
  return call("API_GetGameList.php",{i:cid,f:1}).then(function(r){
    if(r.err)return{err:r.err};
    var l=(Array.isArray(r.data)?r.data:[]).map(function(x){return[num(pick(x,"ID","id")),String(pick(x,"Title","title")||""),String(pick(x,"ImageIcon","imageIcon")||""),num(pick(x,"NumAchievements","numAchievements")),String(pick(x,"ConsoleName","consoleName")||""),cid]});
    if(hasDb())DB.cacheSet(key,l);
    return l})}
function search(q,ids,say){
  var errs=[],out=[];
  function add(l){
    if(l&&l.err){errs.push(l.err);return}
    (l||[]).forEach(function(g){var s=score(q,g[1]);if(s>=0.5)out.push({id:g[0],title:g[1],icon:g[2],n:g[3],cname:g[4],cid:g[5],s:s})})}
  function done(){out.sort(function(a,b){return b.s-a.s||String(a.title).localeCompare(String(b.title))});return{list:out.slice(0,15),err:errs[0]||""}}
  if(ids.length<=3)return Promise.all(ids.map(function(id){return gameList(id)})).then(function(ls){ls.forEach(add);return done()});
  var i=0;
  function next(){
    if(i>=ids.length)return Promise.resolve(done());
    if(say)say("Procurando \""+q+"\" em todos os consoles ("+(i+1)+" de "+ids.length+")…");
    return gameList(ids[i++]).then(add).then(next)}
  return next()}

/* ---- vínculo e sincronização ---- */
function getLink(gid){return hasDb()?DB.q("SELECT * FROM links WHERE game_id=? AND source='retro'",[gid])[0]||null:null}
function logRun(gid,ok,msg){if(hasDb())DB.x("INSERT INTO sync_runs(source,game_id,at,ok,message) VALUES(?,?,?,?,?)",["retro",gid,Date.now(),ok?1:0,msg||""])}
function refresh(){if(window.Ach&&Ach.refresh)Ach.refresh()}
function link(gid,it){
  if(!hasDb())return false;
  return DB.x("INSERT OR REPLACE INTO links(game_id,source,ext_game_id,title,console_id,console_name,image,num_ach,linked_at,meta) VALUES(?,?,?,?,?,?,?,?,?,?)",[gid,"retro",String(it.id),it.title,it.cid||0,it.cname||"",it.icon||"",it.n||0,Date.now(),"{}"])}
function unlink(gid){
  if(!hasDb())return;
  DB.batch([["DELETE FROM links WHERE game_id=? AND source='retro'",[gid]],["DELETE FROM achievements WHERE game_id=? AND source='retro'",[gid]],["DELETE FROM history WHERE game_id=? AND source='retro'",[gid]]])}
function syncGame(gid){
  var lk=getLink(gid);if(!lk)return Promise.resolve({ok:false,msg:"Jogo ainda não identificado"});
  var c=cred();
  return call("API_GetGameInfoAndUserProgress.php",{g:lk.ext_game_id,u:c.u}).then(function(r){
    if(r.err){logRun(gid,false,r.err);return{ok:false,msg:r.err}}
    var j=r.data,ach=pick(j,"Achievements","achievements");
    if(!ach||typeof ach!=="object"||Array.isArray(ach)&&!ach.length){var m="Este jogo não tem conquistas no RetroAchievements";logRun(gid,false,m);return{ok:false,msg:m}}
    var rows=Object.keys(ach).map(function(k){return ach[k]}),prev={};
    DB.q("SELECT ext_id,unlocked FROM achievements WHERE game_id=? AND source='retro'",[gid]).forEach(function(p){prev[p.ext_id]=p.unlocked});
    var L=[],got=0,ids=[];
    rows.forEach(function(a){
      var id=String(pick(a,"ID","id")),title=String(pick(a,"Title","title")||""),desc=String(pick(a,"Description","description")||""),pts=num(pick(a,"Points","points")),
        badge=String(pick(a,"BadgeName","badgeName")||""),ord=num(pick(a,"DisplayOrder","displayOrder")),
        de=ts(pick(a,"DateEarned","dateEarned")),dh=ts(pick(a,"DateEarnedHardcore","dateEarnedHardcore")),has=!!(de||dh),at=dh||de||null,
        extra=JSON.stringify({n:num(pick(a,"NumAwarded","numAwarded")),nh:num(pick(a,"NumAwardedHardcore","numAwardedHardcore")),tr:num(pick(a,"TrueRatio","trueRatio")),ty:String(pick(a,"type","Type")||""),au:String(pick(a,"Author","author")||"")});
      ids.push(id);if(has)got++;
      L.push(["INSERT OR IGNORE INTO achievements(game_id,source,ext_id,title,description,points,secret,badge,order_idx,unlocked,unlocked_at,hardcore,extra) VALUES(?,?,?,?,?,?,0,?,?,?,?,?,?)",[gid,"retro",id,title,desc,pts,badge,ord,has?1:0,at,dh?1:0,extra]]);
      L.push(["UPDATE achievements SET title=?,description=?,points=?,badge=?,order_idx=?,unlocked=?,unlocked_at=?,hardcore=?,extra=? WHERE game_id=? AND source='retro' AND ext_id=?",[title,desc,pts,badge,ord,has?1:0,at,dh?1:0,extra,gid,id]]);
      if(has&&!prev[id])L.push(["INSERT INTO history(game_id,source,ext_id,title,at,kind) VALUES(?,?,?,?,?,?)",[gid,"retro",id,title,at,"unlock"]])});
    if(ids.length&&ids.length<900)L.push(["DELETE FROM achievements WHERE game_id=? AND source='retro' AND ext_id NOT IN ("+ids.map(function(){return"?"}).join(",")+")",[gid].concat(ids)]);
    var meta={players:num(pick(j,"NumDistinctPlayers","NumDistinctPlayersCasual","numDistinctPlayers")),comp:String(pick(j,"UserCompletion","userCompletion")||""),compHc:String(pick(j,"UserCompletionHardcore","userCompletionHardcore")||""),
      box:String(pick(j,"ImageBoxArt","imageBoxArt")||""),pub:String(pick(j,"Publisher","publisher")||""),genre:String(pick(j,"Genre","genre")||""),rel:String(pick(j,"Released","released")||""),sync:Date.now()};
    L.push(["UPDATE links SET num_ach=?,meta=?,title=?,console_name=?,image=? WHERE game_id=? AND source='retro'",[rows.length,JSON.stringify(meta),String(pick(j,"Title","title")||lk.title),String(pick(j,"ConsoleName","consoleName")||lk.console_name||""),String(pick(j,"ImageIcon","imageIcon")||lk.image||""),gid]]);
    L.push(["INSERT INTO sync_runs(source,game_id,at,ok,message) VALUES(?,?,?,?,?)",["retro",gid,Date.now(),1,got+" de "+rows.length]]);
    var ok=DB.batch(L);
    refresh();
    return ok?{ok:true,msg:got+" de "+rows.length+" conquistas desbloqueadas",got:got,total:rows.length}:{ok:false,msg:"Falha ao gravar no banco"}})}
function syncAll(onMsg){
  var ids=hasDb()?DB.q("SELECT game_id FROM links WHERE source='retro'").map(function(r){return r.game_id}):[];
  if(!configured()){onMsg&&onMsg("Configure o RetroAchievements em Settings → APIs e credenciais");return Promise.resolve()}
  if(!ids.length){onMsg&&onMsg("Nenhum jogo vinculado ainda. Abra um jogo de emulador em Achievements e identifique-o.");return Promise.resolve()}
  var i=0,ok=0,fail=0;
  function next(){if(i>=ids.length){onMsg&&onMsg("Concluído: "+ok+" jogo(s) sincronizado(s)"+(fail?", "+fail+" com erro":"")+".");return Promise.resolve()}
    var id=ids[i++];onMsg&&onMsg("Sincronizando "+i+" de "+ids.length+"…");
    return syncGame(id).then(function(r){if(r.ok)ok++;else fail++}).then(next)}
  return next()}


/* ---- automação: identifica e sincroniza todos os jogos de emulador compatíveis ---- */
function readGames(){try{return JSON.parse(localStorage.getItem("bp_games")||"[]")}catch(e){return[]}}
function isEmu(g){return !!(g.emu&&g.emu.pkg)}
function sig(g){return cleanName(g)+"|"+(g.rom&&g.rom.name||"")+"|"+(g.emu&&g.emu.pkg||"")}
function attempt(g){var v=hasDb()?DB.kvGet("raauto:"+g.id):null;return v?jparse(v):null}
function setAttempt(g,r){if(hasDb())DB.kvSet("raauto:"+g.id,JSON.stringify({t:Date.now(),r:r,sig:sig(g)}))}
function confident(list,wide){
  if(!list.length)return null;
  var b=list[0],n=list[1];
  if(b.s===1&&(!n||n.s<1))return b;
  if(wide)return null;
  if(b.s>=0.85&&(!n||b.s-n.s>=0.15))return b;
  return null}
function needSync(lk,force){var m=jparse(lk.meta)||{};return force||!m.sync||Date.now()-m.sync>6*3600*1000}
function pendingIds(){return readGames().filter(function(g){var a=attempt(g);return isEmu(g)&&!getLink(g.id)&&a&&a.r==="pending"}).map(function(g){return g.id})}
var running=false;
function autoAll(o){
  o=o||{};var say=o.onMsg||function(){},force=!!o.force;
  if(running)return Promise.resolve({busy:true});
  if(!configured())return Promise.resolve({skip:"config"});
  if(!hasDb())return Promise.resolve({skip:"db"});
  if(!force&&Date.now()-Number(DB.kvGet("ra:last")||0)<6*3600*1000)return Promise.resolve({skip:"recent"});
  var games=readGames().filter(isEmu);
  if(!games.length){DB.kvSet("ra:last",String(Date.now()));DB.kvSet("ra:summary","Nenhum jogo de emulador na biblioteca.");return Promise.resolve({total:0})}
  running=true;
  var S={total:games.length,linked:0,pend:0,nocon:0,none:0,na:0,synced:0,errs:0,first:"",got:0};
  function fail(m){S.errs++;if(!S.first)S.first=m}
  function finish(){
    var p=[S.total+" jogo(s) de emulador",S.linked+" vinculado(s) agora",S.synced+" sincronizado(s)"];
    if(S.pend)p.push(S.pend+" precisa(m) da sua confirmação");
    if(S.none+S.nocon)p.push((S.none+S.nocon)+" sem correspondência");
    if(S.na)p.push(S.na+" sem suporte (Switch)");
    if(S.errs)p.push(S.errs+" com erro: "+S.first);
    var text=p.join(" · ");
    DB.kvSet("ra:summary",text);DB.kvSet("ra:last",String(S.errs?Date.now()-5*3600*1000:Date.now()));
    running=false;say(text);refresh();return S}
  say("RetroAchievements: carregando consoles…");
  return consoles().then(function(cons){
    if(!cons.length){fail("não consegui carregar a lista de consoles (confira a chave e a internet)");return finish()}
    allCons=cons;
    var i=0;
    function nextGame(){
      if(i>=games.length)return Promise.resolve();
      var g=games[i++];say("RetroAchievements: "+i+" de "+games.length+" · "+g.name);
      var lk=getLink(g.id);
      if(lk)return(needSync(lk,force)?syncGame(g.id).then(function(r){if(r.ok)S.synced++;else fail(r.msg)}):Promise.resolve()).then(nextGame);
      var d=detect(g);
      if(d.na){S.na++;return nextGame()}
      var at=attempt(g);
      if(!force&&at&&at.sig===sig(g)&&Date.now()-at.t<7*DAY){if(at.r==="pending")S.pend++;else if(at.r==="none")S.none++;else if(at.r==="nocon")S.nocon++;return nextGame()}
      var saved=DB.kvGet("raconsole:"+g.id),ids=saved?[Number(saved)]:resolveIds(d.keys,cons),wide=false;
      if(!ids.length){wide=true;ids=cons.map(function(c){return c.id})}
      return search(cleanName(g),ids,say).then(function(r){
        var best=confident(r.list,wide);
        if(best){link(g.id,best);setAttempt(g,"linked");S.linked++;return syncGame(g.id).then(function(x){if(x.ok)S.synced++;else fail(x.msg)})}
        if(r.err&&!r.list.length){fail(r.err);return}
        if(r.list.length&&!wide){setAttempt(g,"pending");S.pend++}
        else{setAttempt(g,wide?"nocon":"none");if(wide)S.nocon++;else S.none++}
      }).then(nextGame)}
    return nextGame().then(finish)})
  .catch(function(e){fail(String(e&&e.message||e));return finish()})}

/* ---- painel na página do jogo ---- */
function panel(g){
  var emu=!!(g.emu&&g.emu.pkg),h='<div class="rapanel" id="rapanel">';
  if(!emu)return h+'<b>RetroAchievements</b><p class="mu">Jogos de Android não existem no RetroAchievements. Eles entrarão pelo site VORTEX Achievements.</p></div>';
  if(!hasDb())return h+'<b>RetroAchievements</b><p class="mu">Disponível só no app (precisa do banco de dados).</p></div>';
  if(!configured())return h+'<b>RetroAchievements</b><p class="mu">Configure seu usuário e a Web API Key para identificar este jogo.</p><div class="btrow"><button class="bt sm" data-ra="settings" style="margin:0">Abrir configurações</button></div></div>';
  var lk=getLink(g.id);
  if(!lk){var d=detect(g),lab=d.keys.map(function(k){return LABEL[k]||k}).join(" ou ");
    if(d.na)return h+'<b>RetroAchievements</b><p class="mu">O RetroAchievements não tem conquistas para Switch. Este jogo poderá entrar pelo site VORTEX Achievements.</p></div>';
    var at=attempt(g),st=at&&at.r==="pending"?"Encontrei jogos parecidos, mas preciso da sua confirmação.":at&&at.r==="none"?"Não achei esse jogo no RetroAchievements com o nome “"+esc(cleanName(g))+"”. Tente buscar com outro nome.":at&&at.r==="nocon"?"Não consegui descobrir o console nem achar uma correspondência exata.":"";
    return h+'<b>RetroAchievements</b><p class="mu">'+(lab?"Console provável: <b>"+esc(lab)+"</b> (pelo "+esc(d.who)+(d.ext?" e pelo arquivo ."+esc(d.ext):"")+").":"Não foi possível descobrir o console sozinho. Escolha na próxima tela.")+(st?"<br>"+st:"")+'</p><div class="btrow"><button class="bt sm" data-ra="identify" style="margin:0">Identificar no RetroAchievements</button></div>'+lastRun(g)+'</div>'}
  var meta=jparse(lk.meta)||{};
  return h+'<div class="rahead">'+(lk.image?'<img src="'+esc(iconUrl(lk.image))+'" alt="">':"")+'<div><b>'+esc(lk.title)+'</b><small>'+esc(lk.console_name||"")+(lk.num_ach?" · "+lk.num_ach+" conquistas":"")+(meta.comp?" · você: "+esc(meta.comp):"")+'</small></div></div>'+
    '<p class="mu">Vinculado ao RetroAchievements'+(meta.sync?" · última sincronização "+new Date(meta.sync).toLocaleString("pt-BR"):" · ainda não sincronizado")+'.</p>'+
    '<div class="btrow"><button class="bt sm" data-ra="sync" style="margin:0">Sincronizar</button><button class="bt ghost sm" data-ra="identify" style="margin:0">Trocar jogo</button><button class="bt ghost sm dg" data-ra="unlink" style="margin:0">Desvincular</button></div><div class="st-msg" id="ra_msg"></div>'+lastRun(g)+'</div>'}
function lastRun(g){
  var r=hasDb()?DB.q("SELECT ok,message,at FROM sync_runs WHERE game_id=? ORDER BY id DESC LIMIT 1",[g.id])[0]:null;
  return r?'<div class="st-msg">Última tentativa: '+(r.ok?"ok":"falhou")+" · "+esc(r.message||"")+" · "+new Date(r.at).toLocaleString("pt-BR")+'</div>':""}
function msg(t){var e=$("#ra_msg");if(e)e.textContent=t}
function act(a,gid,game){
  if(a==="settings"){var it=document.querySelector('#side .it[data-p=settings]');if(it)it.click();return}
  if(a==="sync"){msg("Sincronizando…");syncGame(gid).then(function(r){msg(r.msg);toast(r.ok?"RetroAchievements: "+r.msg:"Falhou: "+r.msg)});return}
  if(a==="unlink"){if(confirm("Desvincular este jogo do RetroAchievements? As conquistas dele saem da lista até você vincular de novo.")){unlink(gid);refresh();toast("Jogo desvinculado")}return}
  if(a==="identify")openIdentify(game)}

/* ---- tela de identificação ---- */
var cur=null,allCons=[];
function setInfo(t){var e=$("#rs_info");if(e)e.innerHTML=t}
function openIdentify(g){
  cur=g;$("#rs_q").value=cleanName(g);$("#rsheet").classList.add("open");
  var d=detect(g),sel=$("#rs_c");sel.innerHTML='<option value="auto">Detectar automaticamente</option>';
  setInfo("Carregando lista de consoles…");$("#rs_list").innerHTML="";
  consoles().then(function(list){
    allCons=list;
    if(!list.length){setInfo("Não foi possível carregar os consoles do RetroAchievements. Verifique a chave e a internet.");return}
    list.slice().sort(function(a,b){return a.name.localeCompare(b.name)}).forEach(function(c){var o=document.createElement("option");o.value=String(c.id);o.textContent=c.name;sel.appendChild(o)});
    var saved=hasDb()?DB.kvGet("raconsole:"+g.id):null;if(saved)sel.value=saved;
    run()})}
function run(){
  var g=cur;if(!g)return;
  var sel=$("#rs_c"),d=detect(g),ids=[],how="";
  if(sel.value&&sel.value!=="auto"){ids=[Number(sel.value)];how="console escolhido por você";if(hasDb())DB.kvSet("raconsole:"+g.id,sel.value)}
  else{if(hasDb())DB.kvSet("raconsole:"+g.id,"");ids=resolveIds(d.keys,allCons);how=d.keys.length?"detectado pelo "+d.who+(d.ext?" e pelo arquivo ."+d.ext:""):""}
  if(!ids.length){setInfo("Não consegui descobrir o console sozinho. Escolha o console na lista acima e toque em Buscar.");$("#rs_list").innerHTML="";return}
  var names=ids.map(function(id){var c=allCons.filter(function(x){return x.id===id})[0];return c?c.name:"#"+id});
  setInfo("Buscando em: <b>"+esc(names.join(", "))+"</b>"+(how?" ("+esc(how)+")":"")+"…");
  var q=$("#rs_q").value.trim();
  search(q,ids).then(function(r){
    var box=$("#rs_list");box.innerHTML="";
    if(r.err&&!r.list.length){setInfo(esc(r.err));return}
    if(!r.list.length){setInfo("Nenhum jogo com esse nome em <b>"+esc(names.join(", "))+"</b>. Tente outro nome ou outro console.");return}
    setInfo("Toque no jogo certo. Console: <b>"+esc(names.join(", "))+"</b>.");
    r.list.forEach(function(it){
      var d=document.createElement("div");d.className="ap";
      if(it.icon){var im=document.createElement("img");im.alt="";im.src=iconUrl(it.icon);d.appendChild(im)}
      var s=document.createElement("span");s.innerHTML=esc(it.title)+'<small class="hn" style="display:block;color:#8b9bb0;font-size:11px">'+esc(it.cname)+" · "+it.n+" conquistas</small>";d.appendChild(s);
      d.onclick=function(){choose(it)};box.appendChild(d)});
    if(r.list[0].s===1&&(r.list.length===1||r.list[1].s<1)&&!window.__raNoAuto){choose(r.list[0])}})}
function choose(it){
  var g=cur;if(!g)return;
  if(!link(g.id,it)){toast("Falha ao gravar o vínculo");return}
  setInfo("Vinculado a <b>"+esc(it.title)+"</b>. Baixando conquistas…");
  syncGame(g.id).then(function(r){$("#rsheet").classList.remove("open");toast(r.ok?"Vinculado: "+r.msg:"Vinculado, mas: "+r.msg);refresh()})}
function bindSheet(){
  $("#rs_x").onclick=function(){$("#rsheet").classList.remove("open")};
  $("#rs_go").onclick=run;$("#rs_c").onchange=run;
  $("#rs_q").onkeydown=function(e){if(e.key==="Enter")run()}}

window.Retro={panel:panel,act:act,syncGame:syncGame,syncAll:syncAll,autoAll:autoAll,pending:pendingIds,detect:detect,score:score,norm:norm,resolveIds:resolveIds,badgeUrl:badgeUrl,iconUrl:iconUrl,configured:configured,getLink:getLink,LABEL:LABEL};
bindSheet();
})();
EOF_FILE
cat > app/src/main/assets/js/gamehub.js <<'EOF_FILE'
/* Game Hub: página de detalhes do jogo (estilo Hydra). Visual personalizável (fundo, logo e ícone),
   sinopse, desenvolvedora, data de lançamento, trailers e imagens (IGDB) e atalho para as conquistas. */
(function(){
"use strict";
var $=function(s){return document.querySelector(s)};
function esc(s){return String(s==null?"":s).replace(/[&<>"]/g,function(c){return{"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;"}[c]})}
function jparse(s){try{return JSON.parse(s)}catch(e){return null}}
function ls(k){try{return localStorage.getItem(k)||""}catch(e){return""}}
function toast(m){var t=$("#toast");if(!t)return;t.textContent=m;t.classList.add("on");clearTimeout(toast.h);toast.h=setTimeout(function(){t.classList.remove("on")},2800)}
function enc(s){return encodeURIComponent(s)}
function useDb(){return !!(window.DB&&DB.available)}
function hasN(){return !!window.Native}
function grad(h){h=+h||200;return"linear-gradient(160deg,hsl("+h+" 70% 48%),hsl("+((h+50)%360)+" 60% 14%))"}
var DAY=86400000,HID=100000,sidN=HID,IMG="https://images.igdb.com/igdb/image/upload/t_";
var ARROW='<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M20 11H7.83l5.59-5.59L12 4l-8 8 8 8 1.41-1.41L7.83 13H20v-2z"/></svg>';
var st={gid:null,tab:"about",meta:null,loading:false,vk:"hero",more:false};
var onRes={},pickQ={hero:[],logo:[],icon:[]};
var F="name,summary,storyline,first_release_date,rating,aggregated_rating,genres.name,platforms.name,involved_companies.developer,involved_companies.publisher,involved_companies.company.name,videos.video_id,videos.name,screenshots.image_id,artworks.image_id,cover.image_id,url";

function games(){try{return JSON.parse(localStorage.getItem("bp_games")||"[]")}catch(e){return[]}}
function findGame(id){return games().filter(function(g){return g.id===id})[0]}
function cleanName(g){var n=String(g.name||"").replace(/^exemplo:\s*/i,"");if(!n&&g.rom&&g.rom.name)n=g.rom.name.replace(/\.[a-z0-9]+$/i,"");return n}
function getMeta(gid){var r=useDb()?DB.q("SELECT data,fetched FROM game_meta WHERE game_id=?",[gid])[0]:null;return r?{d:jparse(r.data)||{},t:r.fetched||0}:null}
function setMeta(gid,d){if(useDb())DB.x("INSERT OR REPLACE INTO game_meta(game_id,data,fetched) VALUES(?,?,?)",[gid,JSON.stringify(d),Date.now()])}

/* ---- IGDB (Twitch) ---- */
function twitch(){return{id:ls("bp_tid"),sec:ls("bp_tsec")}}
function igdbReady(){var t=twitch();return !!(t.id&&t.sec)}
function token(){
  var t=twitch(),c=useDb()?DB.cacheGet("ig:tok",30*DAY):null;
  if(c&&c.token&&c.id===t.id)return Promise.resolve(c);
  if(!window.Net)return Promise.resolve({err:"Rede indisponível"});
  return Net.req("POST","https://id.twitch.tv/oauth2/token?client_id="+enc(t.id)+"&client_secret="+enc(t.sec)+"&grant_type=client_credentials",{}).then(function(r){
    if(r.err)return{err:r.err};
    var j=jparse(r.body);
    if(r.status===200&&j&&j.access_token){var v={token:j.access_token,id:t.id};if(useDb())DB.cacheSet("ig:tok",v);return v}
    return{err:"Credenciais da Twitch inválidas (HTTP "+r.status+")"}})}
function igdb(body){
  if(!igdbReady())return Promise.resolve({err:"Configure a Twitch (Client ID e Secret) em Settings → APIs e credenciais.",cfg:true});
  return token().then(function(t){
    if(t.err)return t;
    return Net.req("POST","https://api.igdb.com/v4/games",{"Client-ID":twitch().id,"Authorization":"Bearer "+t.token,"Accept":"application/json"},body).then(function(r){
      if(r.err)return{err:r.err};
      if(r.status===401){if(useDb())DB.x("DELETE FROM cache WHERE key='ig:tok'");return{err:"A Twitch recusou o token; tente de novo"}}
      var j=jparse(r.body);
      if(r.status!==200||!Array.isArray(j))return{err:"O IGDB respondeu HTTP "+r.status};
      return{data:j}})})}
function conv(x){
  var devs=[],pubs=[];
  (x.involved_companies||[]).forEach(function(c){var n=c.company&&c.company.name;if(!n)return;if(c.developer&&devs.indexOf(n)<0)devs.push(n);if(c.publisher&&pubs.indexOf(n)<0)pubs.push(n)});
  return{id:x.id,name:x.name||"",summary:x.summary||"",story:x.storyline||"",release:x.first_release_date?x.first_release_date*1000:null,devs:devs,pubs:pubs,
    genres:(x.genres||[]).map(function(g){return g.name}),plats:(x.platforms||[]).map(function(p){return p.name}),rating:Math.round(x.aggregated_rating||x.rating||0),
    videos:(x.videos||[]).filter(function(v){return v.video_id}).map(function(v){return{id:v.video_id,name:v.name||"Vídeo"}}),
    shots:(x.screenshots||[]).map(function(s){return s.image_id}),arts:(x.artworks||[]).map(function(s){return s.image_id}),cover:(x.cover&&x.cover.image_id)||"",url:x.url||""}}
function platHint(g){var d=window.Retro&&g.emu&&g.emu.pkg?Retro.detect(g):null;return d&&d.keys.length?(Retro.LABEL[d.keys[0]]||""):""}
function pickBest(list,g){
  var q=cleanName(g),pl=platHint(g),N=window.Retro?Retro.norm:function(s){return String(s).toLowerCase()};
  var sc=list.map(function(x){var s=window.Retro?Retro.score(q,x.name):0;if(pl&&(x.platforms||[]).some(function(p){return N(p.name).indexOf(N(pl))>-1}))s+=0.05;return{x:x,s:s}}).sort(function(a,b){return b.s-a.s});
  return sc.length&&sc[0].s>=0.5?sc[0].x:null}
function fetchInfo(g,force){
  var cur=getMeta(g.id),d=cur?cur.d:{};
  if(!force&&d.igdb&&Date.now()-cur.t<14*DAY)return Promise.resolve(d);
  return igdb('search "'+cleanName(g).replace(/"/g," ")+'"; fields '+F+'; limit 8;').then(function(r){
    if(r.err){d.err=r.err;d.cfg=!!r.cfg;return d}
    delete d.err;delete d.cfg;
    var best=pickBest(r.data,g);
    if(best){d.igdb=conv(best);d.notfound=false}else{d.notfound=true}
    setMeta(g.id,d);return d})}

/* ---- visual automático (SteamGridDB): fundo, logo e ícone ---- */
function sgFirst(kind,name){
  return new Promise(function(res){
    var sg=ls("bp_key");if(!sg||!hasN()||!Native.search){res(null);return}
    var id=++sidN;onRes[id]=function(src,items){delete onRes[id];res(items&&items.length?items[0].u:null)};
    Native.search(id,kind,name,sg,"","")})}
function pickSave(kind,url){return new Promise(function(res){pickQ[kind].push(res);Native.pickImage(kind,url)})}
function autoVisual(g,d){
  d.visual=d.visual||{};d.tried=d.tried||{};
  var kinds=["hero","logo","icon"].filter(function(k){return !d.visual[k]&&!d.tried[k]});
  if(!kinds.length||!ls("bp_key")||!hasN()||!Native.pickImage)return Promise.resolve(false);
  var i=0,changed=false,nm=(d.igdb&&d.igdb.name)||cleanName(g);
  function next(){
    if(i>=kinds.length)return Promise.resolve();
    var k=kinds[i++];
    return sgFirst(k,nm).then(function(u){d.tried[k]=1;if(!u)return;return pickSave(k,u).then(function(r){if(r&&r.url){d.visual[k]=r.url;changed=true}})}).then(next)}
  return next().then(function(){setMeta(g.id,d);return changed})}

/* ---- página ---- */
function heroUrl(g,d){
  var v=d&&d.visual&&d.visual.hero;if(v)return v;
  var b=g.bgL||g.bg||g.bgP;if(b)return b;
  var ig=d&&d.igdb;if(ig&&ig.arts.length)return IMG+"1080p/"+ig.arts[0]+".jpg";if(ig&&ig.shots.length)return IMG+"1080p/"+ig.shots[0]+".jpg";
  return g.cover||""}
function fdate(ms){return ms?new Date(ms).toLocaleDateString("pt-BR",{day:"2-digit",month:"long",year:"numeric"}):""}
function tabsHtml(){var h='<div class="gtabs" id="htabs">';[["about","Sobre"],["media","Mídia"],["ach","Conquistas"]].forEach(function(t){h+='<button data-ht="'+t[0]+'"'+(st.tab===t[0]?' class="on"':"")+'>'+t[1]+'</button>'});return h+"</div>"}
function bodyAbout(g,d){
  var ig=d.igdb,h='<div class="hsec">';
  if(st.loading&&!ig)return h+'<div class="aemp">Buscando as informações do jogo…</div></div>';
  if(d.err)return h+'<div class="aemp">'+esc(d.err)+'</div>'+(d.cfg?'<div class="btrow" style="justify-content:center"><button class="bt sm" data-h="cfg">Abrir configurações</button></div>':'<div class="btrow" style="justify-content:center"><button class="bt sm" data-h="refresh">Tentar de novo</button></div>')+'</div>';
  if(!ig)return h+'<div class="aemp">Não encontrei este jogo no IGDB com o nome “'+esc(cleanName(g))+'”.</div><div class="btrow" style="justify-content:center"><button class="bt sm" data-h="pickgame">Escolher o jogo manualmente</button></div></div>';
  var f=[["Desenvolvedora",ig.devs.join(", ")],["Publicadora",ig.pubs.join(", ")],["Lançamento",fdate(ig.release)],["Gêneros",ig.genres.join(", ")],["Plataformas",ig.plats.join(", ")],["Avaliação",ig.rating?ig.rating+" / 100":""]].filter(function(x){return x[1]});
  h+='<div class="cd hfacts" style="max-width:none">'+f.map(function(x){return'<div class="rw"><span>'+x[0]+'</span><b style="text-align:right;font-size:13px">'+esc(x[1])+'</b></div>'}).join("")+'</div>';
  var syn=ig.summary||"",full=st.more&&ig.story?syn+"\n\n"+ig.story:syn;
  h+='<h3 style="margin:14px 0 8px;font-size:15px">Sinopse</h3><div class="hsyn">'+esc(full||"O IGDB não tem sinopse para este jogo.")+'</div>';
  if(ig.story&&!st.more)h+='<div class="btrow" style="margin-top:8px"><button class="bt ghost sm" data-h="more" style="margin:0">Ler a história completa</button></div>';
  h+='<p class="mu" style="margin-top:12px">Fonte: IGDB (“'+esc(ig.name)+'”). A sinopse vem em inglês.</p><div class="btrow"><button class="bt ghost sm" data-h="pickgame" style="margin:0">Não é esse jogo?</button><button class="bt ghost sm" data-h="refresh" style="margin:0">Atualizar dados</button></div></div>';
  return h}
function bodyMedia(g,d){
  var ig=d.igdb,h='<div class="hsec">';
  if(!ig)return h+'<div class="aemp">'+(st.loading?"Buscando…":"Sem informações do jogo ainda. Veja a aba Sobre.")+'</div></div>';
  h+='<h3 style="margin:0 0 8px;font-size:15px">Trailers e vídeos</h3>';
  if(!ig.videos.length)h+='<div class="mu">O IGDB não tem vídeos para este jogo.</div>';
  ig.videos.forEach(function(v){h+='<button class="hvid" data-yt="'+esc(v.id)+'"><span class="vt"><img src="https://img.youtube.com/vi/'+esc(v.id)+'/hqdefault.jpg" alt="" loading="lazy"></span><span><b style="font-size:13px">'+esc(v.name)+'</b><small style="display:block;color:var(--mu);font-size:11px;margin-top:2px">Abre no YouTube</small></span></button>'});
  var imgs=ig.shots.map(function(i){return{t:IMG+"screenshot_med/"+i+".jpg",u:IMG+"1080p/"+i+".jpg"}}).concat(ig.arts.map(function(i){return{t:IMG+"screenshot_med/"+i+".jpg",u:IMG+"1080p/"+i+".jpg"}}));
  h+='<h3 style="margin:16px 0 8px;font-size:15px">Imagens</h3>';
  if(!imgs.length)h+='<div class="mu">O IGDB não tem imagens para este jogo.</div>';
  else h+='<div class="hshots">'+imgs.map(function(x){return'<img src="'+esc(x.t)+'" data-full="'+esc(x.u)+'" alt="" loading="lazy">'}).join("")+'</div>';
  return h+'</div>'}
function bodyAch(g,d){
  var s=window.Ach&&Ach.statsFor?Ach.statsFor(g.id):null,h='<div class="hsec">';
  h+='<div class="gstats" style="max-width:none"><div class="gst"><b>'+(s?s.total:0)+'</b><span>Total</span></div><div class="gst"><b>'+(s?s.unl:0)+'</b><span>Desbloqueadas</span></div><div class="gst"><b>'+(s?s.pct:0)+'%</b><span>Concluído</span></div></div>';
  h+='<div class="btrow"><button class="bt sm" data-h="ach" style="margin:0">Abrir a lista de conquistas</button></div>';
  h+='<p class="mu" style="margin-top:12px">As conquistas vêm do RetroAchievements (jogos de emulador), do Xbox (via OpenXBL) e das que você cria. PlayStation: sem API oficial; veja Settings → Contas e integrações.</p></div>';
  return h}
function paint(){
  var g=findGame(st.gid);if(!g){close(true);return}
  var d=st.meta||{},ig=d.igdb,vis=d.visual||{},hero=heroUrl(g,d);
  var icon=vis.icon||(ig&&ig.cover?IMG+"cover_small/"+ig.cover+".jpg":g.cover||"");
  var sub=[ig&&ig.devs.length?ig.devs[0]:"",ig&&ig.release?new Date(ig.release).getFullYear():""].filter(Boolean).join(" · ");
  var h='<div class="hhero'+(hero&&hero===g.cover?" cv":"")+'" style="'+(hero?"background-image:url('"+esc(hero)+"')":"background:"+grad(g.hue))+'"><div class="hshade"></div>'+
    '<button class="mbtn hback" id="hbk" aria-label="Voltar">'+ARROW+'</button>'+
    '<div class="hbar">'+(icon?'<img class="hico" src="'+esc(icon)+'" alt="">':"")+'<div class="hid">'+(vis.logo?'<img class="hlogo" src="'+esc(vis.logo)+'" alt="'+esc(g.name)+'">':'<h2>'+esc(g.name)+'</h2>')+(sub?'<small>'+esc(sub)+'</small>':"")+'</div></div></div>'+
    '<div class="hact"><button class="bt" data-h="play">Jogar</button><button class="bt ghost" data-h="ach">Conquistas</button><button class="bt ghost" data-h="vis">Editar visual</button></div>'+tabsHtml()+
    (st.tab==="media"?bodyMedia(g,d):st.tab==="ach"?bodyAch(g,d):bodyAbout(g,d));
  var b=$("#hubbody"),sc=b.scrollTop;b.innerHTML=h;b.scrollTop=sc}

function open(gid){
  var g=findGame(gid);if(!g)return;
  st.gid=gid;st.tab="about";st.more=false;var c=getMeta(gid);st.meta=c?c.d:{};st.loading=true;
  paint();var p=$("#pg-hub");p.classList.add("show");p.setAttribute("aria-hidden","false");
  var stale=!c||!c.d.igdb||Date.now()-c.t>14*DAY;
  (stale?fetchInfo(g,false):Promise.resolve(st.meta)).then(function(d){
    if(st.gid!==gid)return;st.meta=d;paint();
    return autoVisual(g,d).then(function(ch){if(st.gid===gid){st.meta=getMeta(gid)?getMeta(gid).d:d;st.loading=false;paint()}})
  }).then(function(){st.loading=false}).catch(function(){st.loading=false;if(st.gid===gid)paint()})}
function close(silent){
  var p=$("#pg-hub");if(!p||!p.classList.contains("show"))return false;
  p.classList.remove("show");p.setAttribute("aria-hidden","true");st.gid=null;return true}
function back(){var v=$("#hview");if(v&&v.classList.contains("open")){v.classList.remove("open");return true}return close()}

/* ---- editor de visual ---- */
function setVk(k){
  st.vk=k;[].forEach.call(document.querySelectorAll("#vsheet [data-vk]"),function(b){b.classList.toggle("on",b.dataset.vk===k)});
  $("#vg").className="grid"+(k==="hero"?" hw":k==="logo"?" hl":k==="icon"?" hq":"")}
function openVis(){
  var g=findGame(st.gid);if(!g)return;
  $("#vq").value=(st.meta&&st.meta.igdb&&st.meta.igdb.name)||cleanName(g);
  setVk(st.vk==="game"?"hero":st.vk||"hero");$("#vsheet").classList.add("open");vsearch()}
function vst(t){$("#vst").textContent=t}
function vsearch(){
  var k=st.vk,q=$("#vq").value.trim(),box=$("#vg");box.innerHTML="";
  if(!q){vst("Digite o nome do jogo.");return}
  if(k==="game")return gameSearch(q);
  var sg=ls("bp_key"),tw=twitch(),useI=k==="hero"&&igdbReady();
  if(!sg&&!useI){vst("Configure a chave da SteamGridDB em Settings → APIs e credenciais para buscar "+(k==="hero"?"fundos":k==="logo"?"logos":"ícones")+".");return}
  if(!hasN()||!Native.search){vst("Disponível só no app Android.");return}
  var id=++sidN,pend=(sg?1:0)+(useI?1:0),tot=0,errs=[];
  vst("Buscando…");
  onRes[id]=function(src,items,err){
    pend--;tot+=items.length;if(err)errs.push(src+": "+err);
    items.forEach(function(it){
      var d=document.createElement("div");d.className="gi";var im=document.createElement("img");im.alt="";im.loading="lazy";im.src=it.t;
      var b=document.createElement("span");b.textContent=src==="SteamGridDB"?"Steam":"Twitch";d.appendChild(im);d.appendChild(b);
      d.onclick=function(){choose(k,it.u,d)};box.appendChild(d)});
    vst(pend>0?"Buscando… "+tot:(tot?tot+" opções. Toque para escolher.":"Nada encontrado"+(errs.length?" ("+errs.join("; ")+")":".")))};
  Native.search(id,k,q,sg,useI?tw.id:"",useI?tw.sec:"")}
function choose(k,url,el){
  if(el)el.classList.add("busy");vst("Baixando imagem…");
  pickSave(k,url).then(function(r){
    if(el)el.classList.remove("busy");
    if(!r||!r.url){vst("Falhou: "+((r&&r.err)||"imagem inválida"));return}
    var d=st.meta||{};d.visual=d.visual||{};d.visual[k]=r.url;st.meta=d;setMeta(st.gid,d);paint();vst("Pronto. Você pode escolher outra ou fechar.")})}
function gameSearch(q){
  vst("Buscando no IGDB…");
  igdb('search "'+q.replace(/"/g," ")+'"; fields name,first_release_date,platforms.name,cover.image_id; limit 12;').then(function(r){
    var box=$("#vg");box.className="grid";box.innerHTML="";
    if(r.err){vst(r.err);return}
    if(!r.data.length){vst("Nada encontrado.");return}
    vst("Toque no jogo certo.");
    r.data.forEach(function(x){
      var d=document.createElement("div");d.className="ap";d.style.gridColumn="1/-1";
      if(x.cover&&x.cover.image_id){var im=document.createElement("img");im.alt="";im.src=IMG+"cover_small/"+x.cover.image_id+".jpg";d.appendChild(im)}
      var s=document.createElement("span");s.innerHTML=esc(x.name)+'<small style="display:block;color:#8b9bb0;font-size:11px">'+esc([x.first_release_date?new Date(x.first_release_date*1000).getFullYear():"",(x.platforms||[]).slice(0,3).map(function(p){return p.name}).join(", ")].filter(Boolean).join(" · "))+'</small>';d.appendChild(s);
      d.onclick=function(){useGame(x.id)};box.appendChild(d)})})}
function useGame(id){
  vst("Carregando o jogo escolhido…");
  igdb("where id = "+Number(id)+"; fields "+F+"; limit 1;").then(function(r){
    if(r.err||!r.data.length){vst(r.err||"Não encontrado");return}
    var d=st.meta||{};d.igdb=conv(r.data[0]);d.notfound=false;delete d.err;st.meta=d;setMeta(st.gid,d);
    $("#vsheet").classList.remove("open");paint();toast("Jogo atualizado")})}

/* ---- eventos ---- */
function bind(){
  var pg=$("#pg-hub");
  pg.addEventListener("click",function(e){
    var t=e.target;
    if(t.closest("#hbk")){close();return}
    var tb=t.closest("[data-ht]");if(tb){st.tab=tb.dataset.ht;paint();return}
    var yt=t.closest("[data-yt]");if(yt){var u="https://www.youtube.com/watch?v="+yt.dataset.yt;if(!(hasN()&&Native.openUrl&&Native.openUrl(u)))toast("Não foi possível abrir o YouTube");return}
    var im=t.closest("[data-full]");if(im){var v=$("#hview");v.querySelector("img").src=im.dataset.full;v.classList.add("open");return}
    var b=t.closest("[data-h]");if(!b)return;
    var a=b.dataset.h,g=findGame(st.gid);
    if(a==="play"){if(window.bpLaunch)bpLaunch(st.gid)}
    else if(a==="ach"){var it=document.querySelector('#side .it[data-p=achievements]');if(it)it.click();if(window.Ach&&Ach.openGame)Ach.openGame(g.id)}
    else if(a==="vis")openVis();
    else if(a==="more"){st.more=true;paint()}
    else if(a==="refresh"){st.loading=true;paint();fetchInfo(g,true).then(function(d){st.meta=d;st.loading=false;paint()})}
    else if(a==="pickgame"){st.vk="game";openVis();setVk("game");vsearch()}
    else if(a==="cfg"){var s=document.querySelector('#side .it[data-p=settings]');if(s)s.click()}});
  $("#hview").addEventListener("click",function(){this.classList.remove("open")});
  $("#vx").onclick=function(){$("#vsheet").classList.remove("open")};
  $("#vgo").onclick=vsearch;
  $("#vq").onkeydown=function(e){if(e.key==="Enter")vsearch()};
  [].forEach.call(document.querySelectorAll("#vsheet [data-vk]"),function(b){b.onclick=function(){setVk(b.dataset.vk);vsearch()}});
  $("#vclr").onclick=function(){
    var k=st.vk;if(k==="game"){vst("Escolha um jogo na lista.");return}
    var d=st.meta||{};d.visual=d.visual||{};delete d.visual[k];d.tried=d.tried||{};d.tried[k]=1;st.meta=d;setMeta(st.gid,d);paint();vst("Removido.")};
  var dt=$("#dt");if(dt)dt.addEventListener("click",function(){var id=window.bpSel&&bpSel();if(id)open(id);else toast("Selecione um jogo")})}

/* resultados e downloads do lado nativo (sem atrapalhar o fluxo da Home) */
var prevR=window.onResults,prevP=window.onPicked;
window.onResults=function(id,k,src,items,err){
  if(id>=HID){var f=onRes[id];if(f)f(src,items||[],err);return}
  if(prevR)return prevR.apply(this,arguments)};
window.onPicked=function(k,url,err){
  if(pickQ[k]){var f=pickQ[k].shift();if(f)f({url:url,err:err});return}
  if(prevP)return prevP.apply(this,arguments)};

window.Hub={open:open,close:close,back:back,fetchInfo:fetchInfo};
bind();
})();
EOF_FILE
cat > app/src/main/assets/js/xbox.js <<'EOF_FILE'
/* Xbox (experimental): conquistas via OpenXBL (serviço de terceiros). O usuário entra no xbl.io com a conta Microsoft
   (na página da Microsoft) e cria uma chave de API; o app só guarda essa chave, nunca a senha. */
(function(){
"use strict";
var $=function(s){return document.querySelector(s)};
function esc(s){return String(s==null?"":s).replace(/[&<>"]/g,function(c){return{"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;"}[c]})}
function jparse(s){try{return JSON.parse(s)}catch(e){return null}}
function ls(k){try{return localStorage.getItem(k)||""}catch(e){return""}}
function toast(m){var t=$("#toast");if(!t)return;t.textContent=m;t.classList.add("on");clearTimeout(toast.h);toast.h=setTimeout(function(){t.classList.remove("on")},3000)}
var BASE="https://xbl.io/api/v2",DAY=86400000;
function hasDb(){return !!(window.DB&&DB.available)}
function key(){return ls("bp_xblkey")}
function configured(){return !!key()}
function call(path){
  if(!key())return Promise.resolve({err:"Configure a chave do OpenXBL em Settings → APIs e credenciais"});
  if(!window.Net)return Promise.resolve({err:"Rede indisponível"});
  return Net.req("GET",BASE+path,{"X-Authorization":key(),"Accept":"application/json"}).then(function(r){
    if(r.err)return{err:r.err};
    if(r.status===401||r.status===403)return{err:"Chave do OpenXBL inválida (HTTP "+r.status+")"};
    if(r.status===429)return{err:"Limite de pedidos do OpenXBL atingido; tente mais tarde"};
    var j=jparse(r.body);
    if(r.status!==200||j==null)return{err:"O OpenXBL respondeu HTTP "+r.status+(r.body?": "+String(r.body).replace(/\s+/g," ").slice(0,100):"")};
    return{data:j}})}
/* leitura tolerante: o formato exato da resposta vem do serviço de terceiros */
function walk(o,fn,d){d=d||0;if(d>6||o==null)return;if(fn(o))return o;if(typeof o==="object"){var ks=Object.keys(o);for(var i=0;i<ks.length;i++){var r=walk(o[ks[i]],fn,d+1);if(r!==undefined)return r}}}
function findArr(o,prop){var r=walk(o,function(x){return Array.isArray(x)&&x.length&&x[0]&&typeof x[0]==="object"&&x[0][prop]!==undefined});return r}
function findXuid(o){var v;walk(o,function(x){if(x&&typeof x==="object"&&!Array.isArray(x)){var k=Object.keys(x);for(var i=0;i<k.length;i++){if(/^xuid$/i.test(k[i])&&/^\d{12,20}$/.test(String(x[k[i]]))){v=String(x[k[i]]);return true}}if(/^\d{15,17}$/.test(String(x.id||""))&&(x.settings||x.hostId||x.isSponsoredUser!==undefined)){v=String(x.id);return true}}return false});return v}
function findTag(o){var v;walk(o,function(x){if(x&&x.id==="Gamertag"&&x.value){v=x.value;return true}if(x&&typeof x==="object"&&typeof x.gamertag==="string"){v=x.gamertag;return true}return false});return v}
function getXuid(){
  var c=hasDb()?DB.kvGet("xbox:xuid"):"";if(c)return Promise.resolve({xuid:c});
  return call("/account").then(function(r){
    if(r.err)return r;
    var x=findXuid(r.data);if(!x)return{err:"Não consegui ler o XUID da sua conta no OpenXBL"};
    if(hasDb()){DB.kvSet("xbox:xuid",x);DB.kvSet("xbox:tag",findTag(r.data)||"")}
    return{xuid:x}})}
function titles(xuid){
  var c=hasDb()?DB.cacheGet("xbox:titles",DAY):null;if(c)return Promise.resolve(c);
  return call("/player/titleHistory/"+xuid).then(function(r){
    if(r.err)return{err:r.err};
    var arr=findArr(r.data,"titleId")||[];
    var l=arr.map(function(t){return{id:String(t.titleId),name:String(t.name||""),img:String(t.displayImage||""),dev:Array.isArray(t.devices)?t.devices.join(","):String(t.devices||"")}}).filter(function(t){return t.id&&t.name});
    if(hasDb())DB.cacheSet("xbox:titles",l);
    return l})}
function ts(s){if(!s)return null;var t=Date.parse(s);return(isNaN(t)||t<9.46e11)?null:t}
function link(gid,t){
  return DB.x("INSERT OR REPLACE INTO links(game_id,source,ext_game_id,title,console_id,console_name,image,num_ach,linked_at,meta) VALUES(?,?,?,?,?,?,?,?,?,?)",[gid,"xbox",t.id,t.name,0,"Xbox",t.img||"",0,Date.now(),JSON.stringify({dev:t.dev||""})])}
function getLink(gid){return hasDb()?DB.q("SELECT * FROM links WHERE game_id=? AND source='xbox'",[gid])[0]||null:null}
function log(gid,ok,m){if(hasDb())DB.x("INSERT INTO sync_runs(source,game_id,at,ok,message) VALUES(?,?,?,?,?)",["xbox",gid,Date.now(),ok?1:0,m||""])}
function refresh(){if(window.Ach&&Ach.refresh)Ach.refresh()}
function getAch(xuid,id,dev){
  var paths=["/achievements/player/"+xuid+"/title/"+id,"/achievements/x360/"+xuid+"/title/"+id];
  if(/360/i.test(dev||""))paths.reverse();
  function tryP(i){
    return call(paths[i]).then(function(r){
      var arr=r.data?(findArr(r.data,"progressState")||findArr(r.data,"name")||[]):[];
      if(arr.length)return{arr:arr};
      if(i+1<paths.length)return tryP(i+1);
      return{err:r.err||"O OpenXBL não devolveu conquistas para este jogo"}})}
  return tryP(0)}
function syncGame(gid){
  var lk=getLink(gid);if(!lk)return Promise.resolve({ok:false,msg:"Jogo ainda não vinculado ao Xbox"});
  var meta0=jparse(lk.meta)||{};
  return getXuid().then(function(x){
    if(x.err){log(gid,false,x.err);return{ok:false,msg:x.err}}
    return getAch(x.xuid,lk.ext_game_id,meta0.dev).then(function(r){
      if(r.err){log(gid,false,r.err);return{ok:false,msg:r.err}}
      var arr=r.arr,prev={};
      DB.q("SELECT ext_id,unlocked FROM achievements WHERE game_id=? AND source='xbox'",[gid]).forEach(function(p){prev[p.ext_id]=p.unlocked});
      var L=[],got=0,ids=[];
      arr.forEach(function(a,i){
        var tu=ts(a.progression&&a.progression.timeUnlocked)||ts(a.timeUnlocked),
          has=a.progressState==="Achieved"||a.unlocked===true||a.isUnlocked===true||(!!tu&&a.progressState!=="NotStarted"),
          at=has?(tu||Date.now()):null,id=String(a.id!==undefined?a.id:a.name),
          assets=a.mediaAssets||[],icon=((assets.filter(function(m){return m.type==="Icon"})[0]||assets[0]||{}).url)||a.imageUrl||a.icon||"",gs=0;
        (a.rewards||[]).forEach(function(w){if(!w.type||/gamerscore/i.test(w.type))gs=Number(w.value)||gs});
        if(!gs)gs=Number(a.gamerscore||a.gamerScore||0)||0;
        var desc=has?(a.description||a.lockedDescription||""):(a.lockedDescription||a.description||""),
          extra=JSON.stringify({pr:a.rarity&&a.rarity.currentPercentage!==undefined?Number(a.rarity.currentPercentage):null});
        ids.push(id);if(has)got++;
        L.push(["INSERT OR IGNORE INTO achievements(game_id,source,ext_id,title,description,points,secret,badge,order_idx,unlocked,unlocked_at,hardcore,extra) VALUES(?,?,?,?,?,?,?,?,?,?,?,0,?)",[gid,"xbox",id,String(a.name||""),desc,gs,a.isSecret?1:0,icon,i,has?1:0,at,extra]]);
        L.push(["UPDATE achievements SET title=?,description=?,points=?,secret=?,badge=?,order_idx=?,unlocked=?,unlocked_at=?,extra=? WHERE game_id=? AND source='xbox' AND ext_id=?",[String(a.name||""),desc,gs,a.isSecret?1:0,icon,i,has?1:0,at,extra,gid,id]]);
        if(has&&!prev[id])L.push(["INSERT INTO history(game_id,source,ext_id,title,at,kind) VALUES(?,?,?,?,?,?)",[gid,"xbox",id,String(a.name||""),at,"unlock"]])});
      if(ids.length&&ids.length<900)L.push(["DELETE FROM achievements WHERE game_id=? AND source='xbox' AND ext_id NOT IN ("+ids.map(function(){return"?"}).join(",")+")",[gid].concat(ids)]);
      meta0.sync=Date.now();
      L.push(["UPDATE links SET num_ach=?,meta=? WHERE game_id=? AND source='xbox'",[arr.length,JSON.stringify(meta0),gid]]);
      L.push(["INSERT INTO sync_runs(source,game_id,at,ok,message) VALUES(?,?,?,?,?)",["xbox",gid,Date.now(),1,got+" de "+arr.length]]);
      var ok=DB.batch(L);refresh();
      return ok?{ok:true,msg:got+" de "+arr.length+" conquistas",got:got,total:arr.length}:{ok:false,msg:"Falha ao gravar no banco"}})})}
function attempt(g){var v=hasDb()?DB.kvGet("xbauto:"+g.id):null;return v?jparse(v):null}
function setAttempt(g,r){if(hasDb())DB.kvSet("xbauto:"+g.id,JSON.stringify({t:Date.now(),r:r,n:g.name}))}
var running=false;
function autoAll(o){
  o=o||{};var say=o.onMsg||function(){},force=!!o.force;
  if(running||!configured()||!hasDb())return Promise.resolve({skip:true});
  if(!force&&Date.now()-Number(DB.kvGet("xbox:last")||0)<6*3600*1000)return Promise.resolve({skip:true});
  var games=[];try{games=JSON.parse(localStorage.getItem("bp_games")||"[]")}catch(e){}
  running=true;var S={linked:0,synced:0,errs:0,first:""};
  function fail(m){S.errs++;if(!S.first)S.first=m}
  function end(){var t=S.linked+" vinculado(s) · "+S.synced+" sincronizado(s)"+(S.errs?" · erro: "+S.first:"");DB.kvSet("xbox:summary",t);DB.kvSet("xbox:last",String(S.errs?Date.now()-5*3600*1000:Date.now()));running=false;say("Xbox: "+t);refresh();return S}
  say("Xbox: lendo seus jogos…");
  return getXuid().then(function(x){
    if(x.err){fail(x.err);return end()}
    return titles(x.xuid).then(function(tl){
      if(tl.err){fail(tl.err);return end()}
      var i=0;
      function next(){
        if(i>=games.length)return Promise.resolve();
        var g=games[i++],lk=getLink(g.id);
        if(lk){var m=jparse(lk.meta)||{};return(force||!m.sync||Date.now()-m.sync>6*3600*1000?syncGame(g.id).then(function(r){if(r.ok)S.synced++;else fail(r.msg)}):Promise.resolve()).then(next)}
        var at=attempt(g);if(!force&&at&&at.n===g.name&&Date.now()-at.t<7*DAY)return next();
        var q=String(g.name||"").replace(/^exemplo:\s*/i,""),best=null,second=null;
        tl.forEach(function(t){var s=window.Retro?Retro.score(q,t.name):0;if(!best||s>best.s){second=best;best={t:t,s:s}}else if(!second||s>second.s)second=best&&s<best.s?{t:t,s:s}:second});
        if(best&&(best.s===1||(best.s>=0.85&&(!second||best.s-second.s>=0.15)))){link(g.id,best.t);setAttempt(g,"linked");S.linked++;return syncGame(g.id).then(function(r){if(r.ok)S.synced++;else fail(r.msg)}).then(next)}
        setAttempt(g,"none");return next()}
      return next().then(end)})}).catch(function(e){fail(String(e&&e.message||e));return end()})}

function panel(g){
  if(!hasDb())return"";
  if(!configured())return'<div class="rapanel"><b>Xbox (OpenXBL)</b><p class="mu">Configure a chave do OpenXBL em Settings para puxar conquistas de jogos Xbox.</p></div>';
  var lk=getLink(g.id);
  if(!lk)return'<div class="rapanel"><b>Xbox (OpenXBL)</b><p class="mu">Este jogo não foi encontrado no seu histórico do Xbox. Só entram jogos que você já jogou no Xbox, com o mesmo nome.</p></div>';
  var m=jparse(lk.meta)||{},r=DB.q("SELECT ok,message,at FROM sync_runs WHERE game_id=? AND source='xbox' ORDER BY id DESC LIMIT 1",[g.id])[0];
  return'<div class="rapanel"><b>Xbox: '+esc(lk.title)+'</b><p class="mu">Vinculado ao seu histórico do Xbox'+(m.sync?" · última sincronização "+new Date(m.sync).toLocaleString("pt-BR"):"")+'.</p><div class="btrow"><button class="bt sm" data-xb="sync" style="margin:0">Sincronizar Xbox</button><button class="bt ghost sm dg" data-xb="unlink" style="margin:0">Desvincular</button></div><div class="st-msg" id="xb_msg">'+(r?"Última tentativa: "+(r.ok?"ok":"falhou")+" · "+esc(r.message||"")+" · "+new Date(r.at).toLocaleString("pt-BR"):"")+'</div></div>'}
function act(a,gid){
  if(a==="sync"){var e=$("#xb_msg");if(e)e.textContent="Sincronizando…";syncGame(gid).then(function(r){toast(r.ok?"Xbox: "+r.msg:"Falhou: "+r.msg);if(!r.ok){var e2=$("#xb_msg");if(e2)e2.textContent=r.msg}})}
  else if(a==="unlink"){if(confirm("Desvincular este jogo do Xbox?")){DB.batch([["DELETE FROM links WHERE game_id=? AND source='xbox'",[gid]],["DELETE FROM achievements WHERE game_id=? AND source='xbox'",[gid]],["DELETE FROM history WHERE game_id=? AND source='xbox'",[gid]]]);refresh()}}}
window.Xbox={configured:configured,autoAll:autoAll,syncGame:syncGame,panel:panel,act:act,call:call,getXuid:getXuid};
})();
EOF_FILE
cat > app/src/main/assets/js/localreader.js <<'EOF_FILE'
/* Leitor local (Etapa 5): lê, SOMENTE para leitura, os arquivos de conquistas do software do usuário
   na pasta autorizada. Cada arquivo é validado antes de importar; arquivos que não seguem o contrato são ignorados. */
(function(){
"use strict";
var $=function(s){return document.querySelector(s)};
function jparse(s){try{return JSON.parse(s)}catch(e){return null}}
function hasDb(){return !!(window.DB&&DB.available)}
function hasN(){return !!(window.Native&&Native.scanDir&&Native.readUri)}
var SCH_A="vortex.achievements/1",SCH_U="vortex.unlock/1",MAXA=2000;
function str(v,max){return typeof v==="string"&&v.length>0&&v.length<=max}
function cfg(){return jparse(localStorage.getItem("bp_set")||"{}")||{}}
function readers(){var r=cfg().readers||{};return{json:r.json!==false,jsonl:r.jsonl!==false}}
function folder(){try{return hasN()&&Native.dirName?Native.dirName("ach"):""}catch(e){return""}}
function games(){try{return JSON.parse(localStorage.getItem("bp_games")||"[]")}catch(e){return[]}}

function validateAch(j){
  if(!j||typeof j!=="object"||Array.isArray(j))return{err:"não é um objeto JSON"};
  if(j.schema!==SCH_A)return{err:"sem o campo schema \""+SCH_A+"\""};
  var g=j.game;if(!g||!str(g.id,80)||!str(g.title,200))return{err:"game.id e game.title são obrigatórios"};
  if(!Array.isArray(j.achievements)||j.achievements.length>MAXA)return{err:"lista achievements inválida"};
  var seen={},list=[];
  for(var i=0;i<j.achievements.length;i++){
    var a=j.achievements[i];
    if(!a||!str(a.id,120)||!str(a.title,200))return{err:"a conquista "+(i+1)+" não tem id ou título"};
    if(seen[a.id])return{err:"id repetido: "+a.id};seen[a.id]=1;
    var at=null;if(a.unlockedAt!=null){at=Date.parse(a.unlockedAt);if(isNaN(at))return{err:"unlockedAt inválido em "+a.id}}
    list.push({id:String(a.id),title:a.title,desc:typeof a.description==="string"?a.description.slice(0,500):"",pts:Math.max(0,parseInt(a.points,10)||0),secret:!!a.secret,at:at,icon:(typeof a.icon==="string"&&/^https:\/\//.test(a.icon))?a.icon:""})}
  return{game:{id:String(g.id),title:g.title,pkg:typeof g.androidPackage==="string"?g.androidPackage:"",platform:typeof g.platform==="string"?g.platform:""},achs:list}}

function matchGame(game){
  var gs=games(),lk=DB.q("SELECT game_id FROM links WHERE source='local' AND ext_game_id=?",[game.id])[0];
  if(lk){var f=gs.filter(function(g){return g.id===lk.game_id})[0];if(f)return f}
  if(game.pkg){var p=gs.filter(function(g){return g.pkg===game.pkg||(g.emu&&g.emu.pkg===game.pkg)})[0];if(p)return p}
  var best=null,second=0;
  gs.forEach(function(g){var s=window.Retro?Retro.score(game.title,g.name):0;if(!best||s>best.s){second=best?best.s:0;best={g:g,s:s}}else if(s>second)second=s});
  if(best&&(best.s===1||(best.s>=0.85&&best.s-second>=0.15)))return best.g;
  return null}

function importAch(g,v,fname){
  var gid=g.id,prev={};
  DB.q("SELECT ext_id,unlocked FROM achievements WHERE game_id=? AND source='local'",[gid]).forEach(function(p){prev[p.ext_id]=p.unlocked});
  var L=[],got=0,ids=[];
  v.achs.forEach(function(a,i){
    var has=a.at!=null;if(has)got++;ids.push(a.id);
    L.push(["INSERT OR IGNORE INTO achievements(game_id,source,ext_id,title,description,points,secret,badge,order_idx,unlocked,unlocked_at,hardcore,extra) VALUES(?,?,?,?,?,?,?,?,?,?,?,0,?)",[gid,"local",a.id,a.title,a.desc,a.pts,a.secret?1:0,a.icon,i,has?1:0,a.at,"{}"]]);
    L.push(["UPDATE achievements SET title=?,description=?,points=?,secret=?,badge=?,order_idx=?,unlocked=CASE WHEN ?=1 THEN 1 ELSE unlocked END,unlocked_at=CASE WHEN ?=1 THEN ? ELSE unlocked_at END WHERE game_id=? AND source='local' AND ext_id=?",[a.title,a.desc,a.pts,a.secret?1:0,a.icon,i,has?1:0,has?1:0,a.at,gid,a.id]]);
    if(has&&!prev[a.id])L.push(["INSERT INTO history(game_id,source,ext_id,title,at,kind) VALUES(?,?,?,?,?,?)",[gid,"local",a.id,a.title,a.at,"unlock"]])});
  if(ids.length&&ids.length<900)L.push(["DELETE FROM achievements WHERE game_id=? AND source='local' AND ext_id NOT IN ("+ids.map(function(){return"?"}).join(",")+")",[gid].concat(ids)]);
  L.push(["INSERT OR REPLACE INTO links(game_id,source,ext_game_id,title,console_id,console_name,image,num_ach,linked_at,meta) VALUES(?,?,?,?,?,?,?,?,?,?)",[gid,"local",v.game.id,v.game.title,0,v.game.platform,"",v.achs.length,Date.now(),JSON.stringify({file:fname})]]);
  L.push(["INSERT INTO sync_runs(source,game_id,at,ok,message) VALUES(?,?,?,?,?)",["local",gid,Date.now(),1,got+" de "+v.achs.length+" ("+fname+")"]]);
  return DB.batch(L)?{ok:true,total:v.achs.length,got:got}:{ok:false}}

function applyEvents(text){
  var lines=text.split(/\r?\n/),R={valid:0,bad:0,applied:0,ignored:0},L=[];
  lines.forEach(function(line){
    if(!line.trim())return;
    var j=jparse(line);
    if(!j||j.schema!==SCH_U||!str(j.gameId,80)||!str(j.achievementId,120)||isNaN(Date.parse(j.unlockedAt))){R.bad++;return}
    R.valid++;
    var lk=DB.q("SELECT game_id FROM links WHERE source='local' AND ext_game_id=?",[j.gameId])[0];
    if(!lk){R.ignored++;return}
    var row=DB.q("SELECT unlocked,title FROM achievements WHERE game_id=? AND source='local' AND ext_id=?",[lk.game_id,j.achievementId])[0];
    if(!row){R.ignored++;return}
    if(row.unlocked)return;
    var at=Date.parse(j.unlockedAt);
    L.push(["UPDATE achievements SET unlocked=1,unlocked_at=? WHERE game_id=? AND source='local' AND ext_id=?",[at,lk.game_id,j.achievementId]]);
    L.push(["INSERT INTO history(game_id,source,ext_id,title,at,kind) VALUES(?,?,?,?,?,?)",[lk.game_id,"local",j.achievementId,row.title,at,"unlock"]]);
    R.applied++});
  if(L.length)DB.batch(L);
  return R}

var running=false;
function scan(o){
  o=o||{};var say=o.onMsg||function(){},force=!!o.force;
  if(running)return Promise.resolve({busy:true});
  if(!hasN()||!hasDb())return Promise.resolve({skip:"app"});
  if(!folder())return Promise.resolve({skip:"folder"});
  if(!force&&Date.now()-Number(DB.kvGet("local:last")||0)<10*60*1000)return Promise.resolve({skip:"recent"});
  var rd=readers(),files=jparse(Native.scanDir("ach"))||[];
  files=files.filter(function(f){return /\.jsonl$/i.test(f.name)?rd.jsonl:rd.json});
  files.sort(function(a,b){return(/\.jsonl$/i.test(a.name)?1:0)-(/\.jsonl$/i.test(b.name)?1:0)});
  var S={files:files.length,valid:0,games:0,ach:0,got:0,events:0,ignored:[],nomatch:[],errs:0};
  running=true;say("Leitor local: lendo "+files.length+" arquivo(s)…");
  var i=0;
  function finish(){
    var tg=DB.q("SELECT COUNT(*) n FROM links WHERE source='local'")[0],ta=DB.q("SELECT COUNT(*) n FROM achievements WHERE source='local'")[0];
    var p=[S.files+" arquivo(s) na pasta",(tg?tg.n:0)+" jogo(s) lido(s)",(ta?ta.n:0)+" conquistas"];
    if(S.events)p.push(S.events+" desbloqueio(s) novo(s) do log");
    if(S.nomatch.length)p.push("sem jogo na biblioteca: "+S.nomatch.slice(0,3).join(", "));
    if(S.ignored.length)p.push(S.ignored.length+" ignorado(s) (fora do contrato)");
    var text=p.join(" · ");
    DB.kvSet("local:summary",text);DB.kvSet("local:last",String(Date.now()));DB.kvSet("local:ignored",JSON.stringify(S.ignored.slice(0,10)));
    running=false;say(text);if(window.Ach&&Ach.refresh)Ach.refresh();return S}
  function next(){
    if(i>=files.length)return Promise.resolve(finish());
    var f=files[i++],sig=f.size+"|"+f.mtime,key="local:f:"+f.uri;
    if(!force&&DB.kvGet(key)===sig)return new Promise(function(r){setTimeout(r,0)}).then(next);
    var text=Native.readUri(f.uri)||"";
    if(!text.trim()){S.ignored.push(f.name+": vazio ou ilegível");return new Promise(function(r){setTimeout(r,0)}).then(next)}
    if(/\.jsonl$/i.test(f.name)){
      var R=applyEvents(text);
      if(!R.valid){S.ignored.push(f.name+": nenhuma linha no formato "+SCH_U)}
      else{S.events+=R.applied;DB.kvSet(key,sig)}
    }else{
      var v=validateAch(jparse(text));
      if(v.err){S.ignored.push(f.name+": "+v.err)}
      else{S.valid++;var g=matchGame(v.game);
        if(!g)S.nomatch.push(v.game.title);
        else{var r=importAch(g,v,f.name);if(r.ok){S.games++;S.ach+=r.total;S.got+=r.got;DB.kvSet(key,sig)}else S.ignored.push(f.name+": falha ao gravar")}}}
    return new Promise(function(r){setTimeout(r,0)}).then(next)}
  return next().catch(function(e){S.errs++;S.ignored.push(String(e&&e.message||e));return finish()})}
function summary(){return hasDb()?{text:DB.kvGet("local:summary")||"",last:Number(DB.kvGet("local:last")||0),ignored:jparse(DB.kvGet("local:ignored")||"[]")||[]}:{text:"",last:0,ignored:[]}}
function auto(){return !!(cfg().autoread&&folder()&&hasDb())}
window.Local={scan:scan,summary:summary,auto:auto,folder:folder,validate:validateAch};
})();
EOF_FILE
cat > app/src/main/res/values/colors.xml <<'EOF_FILE'
<?xml version="1.0" encoding="utf-8"?>
<resources>
    <color name="vortex_bg">#0B1118</color>
</resources>
EOF_FILE
cat > app/src/main/res/drawable/ic_vortex_fg.xml <<'EOF_FILE'
<?xml version="1.0" encoding="utf-8"?>
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="108dp"
    android:height="108dp"
    android:viewportWidth="108"
    android:viewportHeight="108">
    <path
        android:pathData="M82.1,34.8 L79.5,32.0 L76.6,29.6 L73.5,27.5 L70.2,25.8 L66.8,24.6 L63.3,23.7 L59.8,23.2 L56.3,23.1 L52.8,23.4 L49.5,24.2 L46.2,25.2 L43.2,26.6 L40.4,28.4 L37.8,30.4 L35.5,32.6 L33.5,35.1 L31.9,37.7 L30.5,40.5 L29.5,43.4 L28.9,46.3 L28.6,49.2 L28.6,52.1 L28.9,55.0 L29.6,57.7 L30.5,60.3 L31.8,62.8 L33.3,65.0 L35.0,67.0 L36.8,68.8 L38.9,70.3 L41.1,71.6 L43.3,72.6 L45.6,73.3 L48.0,73.7 L50.3,73.9 L52.6,73.7 L54.8,73.3 L56.9,72.7 L58.8,71.9 L60.6,70.8 L62.3,69.6 L63.7,68.2 L65.0,66.7 L66.0,65.1 L66.8,63.4 L67.4,61.7 L67.8,60.0 L67.9,58.3 L67.9,56.6 L67.7,55.0 L67.2,53.5 L66.6,52.1 L65.9,50.8 L65.0,49.7 L64.0,48.7 L63.0,47.8 L61.9,47.2 L60.7,46.7 L59.6,46.4 L58.5,46.3 L57.4,46.3 L56.3,46.4 L55.4,46.7 L54.5,47.2 L53.8,47.7 L53.1,48.3 L52.7,49.0 L52.3,49.8 L52.2,50.6 L52.3,51.5"
        android:strokeColor="#1a9fff"
        android:strokeWidth="6.2"
        android:strokeLineCap="round"
        android:strokeLineJoin="round"
        android:fillColor="#00000000"/>
    <path
        android:pathData="M56.6,87.9 L60.3,87.0 L63.9,85.8 L67.2,84.1 L70.3,82.1 L73.1,79.8 L75.6,77.2 L77.8,74.4 L79.6,71.4 L81.1,68.2 L82.1,65.0 L82.8,61.7 L83.1,58.3 L83.0,55.0 L82.6,51.8 L81.8,48.7 L80.6,45.7 L79.2,43.0 L77.4,40.4 L75.4,38.1 L73.2,36.1 L70.9,34.3 L68.3,32.9 L65.7,31.8 L63.0,31.0 L60.3,30.5 L57.5,30.4 L54.8,30.5 L52.2,31.0 L49.7,31.7 L47.4,32.7 L45.2,34.0 L43.2,35.4 L41.5,37.1 L40.0,38.9 L38.7,40.8 L37.6,42.9 L36.9,45.0 L36.4,47.1 L36.1,49.2 L36.1,51.3 L36.4,53.4 L36.8,55.3 L37.5,57.1 L38.4,58.8 L39.4,60.4 L40.6,61.8 L41.9,62.9 L43.3,63.9 L44.8,64.7 L46.3,65.3 L47.8,65.7 L49.4,65.9 L50.8,65.9 L52.3,65.7 L53.6,65.4 L54.8,64.9 L56.0,64.2 L56.9,63.5 L57.8,62.6 L58.5,61.7 L59.0,60.8 L59.4,59.8 L59.6,58.8 L59.7,57.8 L59.6,56.9 L59.3,56.1 L59.0,55.3 L58.5,54.7 L57.8,54.1 L57.0,53.8"
        android:strokeColor="#7a3cff"
        android:strokeWidth="6.2"
        android:strokeLineCap="round"
        android:strokeLineJoin="round"
        android:fillColor="#00000000"/>
    <path
        android:pathData="M23.3,39.3 L22.2,42.9 L21.6,46.7 L21.3,50.4 L21.5,54.1 L22.1,57.6 L23.1,61.1 L24.4,64.4 L26.1,67.5 L28.1,70.3 L30.4,72.9 L33.0,75.1 L35.7,77.0 L38.6,78.6 L41.6,79.8 L44.7,80.7 L47.8,81.2 L51.0,81.3 L54.0,81.1 L57.0,80.5 L59.9,79.6 L62.6,78.4 L65.1,77.0 L67.4,75.2 L69.4,73.3 L71.2,71.2 L72.7,68.9 L73.9,66.5 L74.8,64.0 L75.4,61.5 L75.7,58.9 L75.7,56.4 L75.4,54.0 L74.9,51.6 L74.1,49.4 L73.1,47.3 L71.8,45.4 L70.4,43.7 L68.8,42.2 L67.1,40.9 L65.3,39.8 L63.4,39.0 L61.4,38.5 L59.5,38.1 L57.6,38.0 L55.8,38.2 L54.0,38.5 L52.3,39.1 L50.7,39.8 L49.3,40.7 L48.0,41.7 L46.9,42.8 L46.0,44.0 L45.3,45.3 L44.7,46.6 L44.4,48.0 L44.2,49.3 L44.2,50.6 L44.3,51.8 L44.6,53.0 L45.1,54.0 L45.6,55.0 L46.3,55.8 L47.0,56.4 L47.8,57.0 L48.7,57.4 L49.5,57.6 L50.4,57.6 L51.2,57.5 L52.0,57.3 L52.7,56.7"
        android:strokeColor="#35e0c2"
        android:strokeWidth="6.2"
        android:strokeLineCap="round"
        android:strokeLineJoin="round"
        android:fillColor="#00000000"/>
    <path
        android:pathData="M49.8,54 a4.2,4.2 0 1,0 8.4,0 a4.2,4.2 0 1,0 -8.4,0"
        android:fillColor="#FFFFFF"/>
</vector>
EOF_FILE
cat > app/src/main/res/mipmap-anydpi-v26/ic_launcher.xml <<'EOF_FILE'
<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@color/vortex_bg"/>
    <foreground android:drawable="@drawable/ic_vortex_fg"/>
    <monochrome android:drawable="@drawable/ic_vortex_fg"/>
</adaptive-icon>
EOF_FILE
cat > app/src/main/res/mipmap-anydpi/ic_launcher.xml <<'EOF_FILE'
<?xml version="1.0" encoding="utf-8"?>
<layer-list xmlns:android="http://schemas.android.com/apk/res/android">
    <item android:drawable="@color/vortex_bg"/>
    <item android:drawable="@drawable/ic_vortex_fg"/>
</layer-list>
EOF_FILE
base64 -d > app/vortex.p12 <<'EOF_B64'
MIIJmwIBAzCCCVQGCSqGSIb3DQEHAaCCCUUEgglBMIIJPTCCBWkGCSqGSIb3DQEHAaCCBVoEggVW
MIIFUjCCBU4GCyqGSIb3DQEMCgECoIIE+zCCBPcwKQYKKoZIhvcNAQwBAzAbBBS7wBHz6ciBvoX1
CnDNPKm1/BzlcAIDAMNQBIIEyHf4kHtHCy9HySry45f9MLl4gDQYJv8nTDzSqW9pivdmtme2101T
w8H4ZN1lrHfQ7rIAZ8ePDLXQTox+ODZtCp7X9rUPpq/RwOStT9h3v4C+yzyTe4a70baUbHe5AdF8
BW07AbyHy/0zgXFXgaSRmzV31zfaJ3v3vIt9xePQIN8Es9vqstZ+HSS4bLuSemfxzfMntjEWZtiK
QT8UrIf+4WXpLDs+vN7PPRBWFegfFTgywp5ErPqGphtZWJ5KGkAH3+jtBS0ot7pmXG7Kdek0nuV8
8InG6ZaRHBebwKK/yFrI5Stq8V/s3vSRQWx3SuCQpWOsg6s9yL8cC5/Yek+eC45vjTKvtDHFMXCf
BejkENVYOjPJ5uS1vkEyBcQ8OjMbB34OGH6fI/j+YuCnn8f5RjM2S4tVdtH9EwIKcfQiXOerYy8U
rNzkDe8F7jMA51dpyMsRmtxaG+k0BKx9TEWN9NyEN3KAmthR4/hg4EIiTDdXaR23sAg0BNdaXMzJ
WqdPdGTsl0JJ5adCwbU87asPug6BmTV3FWWTccsX2FUDHXtAKBtzJjleAEBTKmkqEROTSncpCNab
VqpDzkKaNkuA08xPgdtEMr9DSls9hcqqROkbIOB5J9+jKsKBtTSegUexekMB/Ff96BIw5Q3802Lq
Gh4g7MevxzGDigFL8w9lPjmXwuqX1ecvE6mpTSVD8eef324A66hAXHaIcm9rBfie2+FtSVY1Xsla
00QnkRoL+x5lbEmTHD2QzbquFebl6HpQ89TE0rYB415ldxOP8+8yaCepO43ud1xM7AXT8xsKnbLv
VcfUkbFnqaNFNgRVZIcTXqPw7x9kkR3pgi6RaasMmQO+PpoRC5GCGNh1pzXdQUNIJ9ZJdEMA8lCg
5hQ/iCqfGNDRbaijoIi3dhi6NiPkn71QyJoHdSiwLYk4CvvRwotTf9UX/z4KIl/BMX/34mF/xc/B
4BX9HtoGY9PP0rM6kzZX/MGZ/mdIpuORVvRYIvoe4esLQdBaMyeqWhSUw1EKWxdfvd4dFC9cGAag
bSD3SfC8rXuJPYED079W6g4G8VoM90oNA9qXqIwMiN5sEJYjZPEURpwaNzZlcFUibWUR/ZaowvaP
WRRoV0rBFRvNbxfzkf0+ls6QtnOeaRkVrCgMCVh+7jQQH0jSFlTzUM3mV29Z6cx0dbRvOupDee3T
OZWvlowRx4DF8nELgoSpY2OlSPAM/GKylpQCpwH1DNw1rDW54ejN7FJveYA4esfRArMDt6mdCIA5
klSxkZnRmdYW9n3uvz8bDqeo3XYlXoFyQ1N6MG+wyouzGSUT37h6lTQjiir7jYs/m7RP0s1ipNm0
N0PbSPz/gWpDLHOme49vw65H/jxTsH9oswUT23CXn4evJccmUP7uQD9jovVxW5xlgBaZtKPNQTO9
2Rkq5LSYGCwjdkmrVLaRzbOBHqT8Dd+/QnVcpr9GCWXDUDRS8k7HuzyOx881ZAkvb9kMHEE+rm67
q6eKWMi6jcsiLoOBOdOFW0wlEpZMG55lCnAnX9UNRLuH+mQMwG6x7R0v5eZsOOTgk+YZB9vfbR3w
9XJLgYoiHkYybVkrO7belYq7FFARP2FEo0/VHKrPzDivKkx/H6ZP0itEYPatbzFAMBsGCSqGSIb3
DQEJFDEOHgwAdgBvAHIAdABlAHgwIQYJKoZIhvcNAQkVMRQEElRpbWUgMTc5NjA3MTMwOTc3NjCC
A8wGCSqGSIb3DQEHBqCCA70wggO5AgEAMIIDsgYJKoZIhvcNAQcBMCkGCiqGSIb3DQEMAQYwGwQU
YmC6vAG/lEvfDOlGHEHVyQB8nXYCAwDDUICCA3joEAhSVhILDIyIK6/qQbry2gt5lpxjPSuQ+lOn
7Z7sYYCZzpimcMqaONbcHVZg/HqFrZX9xSgnLxB/rKPCktj3HYrscAk0YRuw7Y+rn2jAevpMPdn2
uxwXc8zyh1SkMBN0ij3y8l7USKsV1Ua9t3ImTn87HaQsf1KFlhNBMbE5al6GP4M5DSWZmQkdIo0N
4gZ5YQ69zR1NP3szGjoe/v3M86qQpA7i2lUFI0nqBt48N42XwtRsQtwiCI1/18a0/PnqxEkuq/p7
pyE7iwUc2h/ieevjsIwff/nWtwM1Z1W2uJA/At/kQ6R3bsAy8P3OtEhMM08GX3UOeQhzRBTZyu95
OPX3KPMxoVHy1MM/0aXzfmZKdJmYhPbLjIb4xFeJ80fjvgyhjVRasAwCrSRbIaRpL/DRTVfqQ1yR
NQQGG7hkCpmI5+HxrJO7czE9uyj3bKLNAgWzEf6hoDj8InRtTpQ7ME5C9Foo8SHC4UrVBEs8u9Fz
565YAAAA5V0pOHJE3lMRohfUGd4SNJdKnFJfpSQSSParWuAID30oiAr0LbtIkk7QF8FWWdLzFiad
WMu5Qt/EulVueWQ+hLgH2LwuslYY3nlsHw1ZBYbBIitz9aPTAZx3dkkdZ9qyl92nOUWHkMRRPXPl
sMWm/Fs5DggXF9ehVXHok8aoDSEydFzbHN2cnkcgEkyDlUWkWmJqafy14VwWUFQLgHDjpzRXidL5
KQHDuQBtkb84v2Hu4LYMqqbaP1lJkXQbIQ+XlOHISno1XB7dUye7atV1KcV5wb8u45+KZ5C2d9H1
dlTO5sKlXqxfLo3J1xKWpfJd1iU0bQbcjI2YxhYSSv1Fo0Hl971vEn9XBjGnhBrrkQ91YH289KU/
OPWrugMxqHqYQ6Ndwu/S18my6bPz3ktOTUKNNzgj/1QtNfM+mi0g0pey490goM1bLqecaNBk5MAg
8PW1tg8jdb4UjP7wnzW1dnftapQaAo8OWnDHXzEOhP3vfWNv4XkzVoCsPqz6sugjv9ZnN6stg3nL
XE22X8v1zg4kNCXHJiXC/k2OWPkkwm/CI/tzpEdb9pGS6FhxWWzm4k3w9R/7jypVVTLEBJrtQU/w
g3KvCCUsaQHk8b5H7LV7qA5RES+smNuziJipdtsU8aoTBJDzNeSPcKthOjosVlGAlnTn4QIy7WBX
0PfZtSYwPjAhMAkGBSsOAwIaBQAEFF3nsY9VGQCndpwCNOoD3amEeo+/BBRBfCGSFurtjU/iYM/z
ma61CIg4AAIDAYag
EOF_B64
