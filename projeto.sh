#!/bin/bash
set -e
mkdir -p app/src/main/java/com/meu/launcher app/src/main/assets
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
        applicationId = "com.meu.launcher"
        minSdk = 24
        targetSdk = 34
        versionCode = 1
        versionName = "1.0"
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
    <application android:label="Launcher" android:theme="@android:style/Theme.Black.NoTitleBar.Fullscreen">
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
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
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
    }

    val prefs by lazy { getSharedPreferences("l", MODE_PRIVATE) }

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
        fun cover(id: String, name: String, key: String) {
            thread {
                var c = ""
                var err = ""
                try {
                    val s = JSONObject(http("https://www.steamgriddb.com/api/v2/search/autocomplete/" + Uri.encode(name), key)).getJSONArray("data")
                    if (s.length() == 0) err = "sem resultado" else {
                        val gid = s.getJSONObject(0).getInt("id")
                        val g = JSONObject(http("https://www.steamgriddb.com/api/v2/grids/game/" + gid + "?dimensions=600x900", key)).getJSONArray("data")
                        if (g.length() > 0) c = img(g.getJSONObject(0).getString("url"), 520) else err = "sem capa"
                    }
                } catch (e: Exception) {
                    err = e.message ?: "erro"
                }
                val js = "window.onCover(" + JSONObject.quote(id) + "," + JSONObject.quote(c) + "," + JSONObject.quote(err) + ")"
                runOnUiThread { web.evaluateJavascript(js, null) }
            }
        }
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
#sheet,#msheet,#lsheet{position:fixed;inset:0;background:rgba(0,0,0,.6);display:flex;align-items:flex-end;justify-content:center;opacity:0;pointer-events:none;transition:opacity .25s;z-index:10}
#sheet.open,#msheet.open,#lsheet.open{opacity:1;pointer-events:auto}
.panel{width:min(520px,100%);max-height:92%;overflow:auto;background:#141c27;border-radius:16px 16px 0 0;padding:18px 18px calc(18px + env(safe-area-inset-bottom,0px));transform:translateY(100%);transition:transform .35s cubic-bezier(.2,.8,.2,1);user-select:text}
#sheet.open .panel,#msheet.open .panel,#lsheet.open .panel{transform:none}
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
.nav{position:fixed;top:50%;transform:translateY(-50%);width:46px;height:68px;border:0;border-radius:12px;background:rgba(0,0,0,.4);color:#fff;font-size:34px;line-height:1;z-index:6;backdrop-filter:blur(4px);-webkit-backdrop-filter:blur(4px);transition:transform .12s,background .2s}
.nav:active{transform:translateY(-50%) scale(.9);background:rgba(0,0,0,.65)}
.nav.l{left:calc(8px + env(safe-area-inset-left,0px))}
.nav.r{right:calc(8px + env(safe-area-inset-right,0px))}
</style>
</head>
<body>
<div class="bg" id="b0"></div><div class="bg" id="b1"></div>
<div class="shade"></div>
<canvas id="fx"></canvas>
<button class="nav l" id="bprev" aria-label="Jogo anterior">‹</button><button class="nav r" id="bnext" aria-label="Próximo jogo">›</button>
<div id="app">
  <div class="top">
    <span class="logo">Minha biblioteca</span>
    <span id="clock">--:--</span>
    <span class="bat"><i><b id="bl"></b></i></span>
    <button class="avatar" id="mn" aria-label="Menu">☰</button>
    <button class="avatar" id="cfg" aria-label="Adicionar jogo">+</button>
  </div>
  <div class="mid">
    <div class="sect" id="sect">Jogos recentes</div>
    <div id="row"></div>
    <div class="info"><div class="t"><h2 id="tt">—</h2><p id="mt"></p></div><button class="play" id="pl">Jogar</button></div>
    <div class="tabs" id="tabs"><button data-t="rec" class="on">Recentes</button><button data-t="fav">Favoritos</button><button data-t="all">Todos</button></div>
    <div class="hint">Deslize para navegar · toque no jogo centralizado para abrir · segure para editar</div>
  </div>
</div>
<div id="sheet"><div class="panel">
  <h3 id="sh">Editar jogo</h3>
  <label>Nome</label><input type="text" id="fn" autocomplete="off">
  <label>Pacote Android (ex.: com.supercell.clashofclans) ou link do app</label><input type="text" id="fp" autocomplete="off" autocapitalize="off" spellcheck="false">
  <label>Cor do jogo</label><input type="range" id="fh" min="0" max="360">
  <div class="row2" style="margin-top:12px"><button class="fbtn" id="bc">Escolher capa</button><button class="fbtn" id="bb">Escolher fundo</button></div>
  <label>Emulador (opcional)</label>
  <select id="fe" class="sel"><option value="">Nenhum (abrir o app normal)</option><option value="ppsspp">PPSSPP (PSP)</option><option value="nether">NetherSX2 / AetherSX2 (PS2)</option><option value="duck">DuckStation (PS1)</option><option value="custom">Outro emulador</option></select>
  <button class="fbtn" id="be" style="width:100%;margin-top:8px">Escolher emulador instalado</button>
  <input type="text" id="fep" placeholder="Pacote do emulador" autocomplete="off" autocapitalize="off" spellcheck="false" style="margin-top:8px">
  <button class="fbtn" id="br" style="width:100%;margin-top:8px">Escolher disco/jogo</button>
  <select id="fem" class="sel" style="margin-top:8px"><option value="view">Abrir o arquivo no emulador (padrão)</option><option value="extra">Enviar o caminho do arquivo (avançado)</option></select>
  <div id="fadv" style="display:none"><input type="text" id="fec" placeholder="Classe da activity do emulador" autocapitalize="off" spellcheck="false"><input type="text" id="fex" placeholder="Nome do extra (ex.: bootPath)" autocapitalize="off" spellcheck="false"></div>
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
  <button class="fbtn" id="mc" style="width:100%;margin-top:10px">Buscar capas na internet</button>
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
<div id="toast"></div>
<script>
(function(){
var $=function(s){return document.querySelector(s)};
var games=load(),tab='rec',sel=null,editing=null,tmp={},hue=205,layer=0;
function seed(){return [["Exemplo: Ação",205],["Exemplo: Aventura",150],["Exemplo: Corrida",30],["Exemplo: Puzzle",290],["Exemplo: RPG",350]].map(function(a,i){return{id:"g"+i,name:a[0],pkg:"",hue:a[1],cover:"",bg:"",fav:i<2,last:0,plays:0}})}
function load(){try{var v=JSON.parse(localStorage.getItem("bp_games"));if(Array.isArray(v)&&v.length)return v}catch(e){}return window.Native?[]:seed()}
function save(){try{localStorage.setItem("bp_games",JSON.stringify(games))}catch(e){toast("Sem espaço para salvar a imagem")}}
function toast(m){var t=$("#toast");t.textContent=String(m).slice(0,140);t.classList.add("on");clearTimeout(toast.h);toast.h=setTimeout(function(){t.classList.remove("on")},3200)}
function list(){var l=games.slice();if(tab==="rec")l.sort(function(a,b){return(b.last||0)-(a.last||0)});else if(tab==="fav")l=l.filter(function(g){return g.fav});else l.sort(function(a,b){return a.name.localeCompare(b.name)});return l}
function grad(h){return"linear-gradient(160deg,hsl("+h+" 70% 48%),hsl("+((h+50)%360)+" 60% 14%))"}
function render(){
  var row=$("#row");row.innerHTML="";var l=list();
  l.forEach(function(g){
    var c=document.createElement("div");c.className="card";c.dataset.id=g.id;
    if(g.cover){c.style.backgroundImage='url("'+g.cover+'")'}else{c.style.background=grad(g.hue);var s=document.createElement("span");s.className="ini";s.textContent=(g.name.replace(/^Exemplo:\s*/,"")[0]||"?").toUpperCase();if(g.icon){s.textContent="";var im=document.createElement("img");im.src=g.icon;im.className="ico";s.appendChild(im)}c.appendChild(s)}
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
  setBg(g);hue=g.hue;document.documentElement.style.setProperty("--ac","hsl("+g.hue+" 85% 60%)");
  if(scroll){var el=document.querySelector('.card[data-id="'+id+'"]');if(el){suppress=true;el.scrollIntoView({behavior:instant?"auto":"smooth",inline:"center",block:"nearest"});setTimeout(function(){suppress=false},instant?60:320)}}}
function ago(t){var m=Math.round((Date.now()-t)/60000);if(m<1)return"agora";if(m<60)return"há "+m+" min";var h=Math.round(m/60);if(h<24)return"há "+h+" h";return"há "+Math.round(h/24)+" d"}
function setBg(g){layer^=1;var n=$("#b"+layer),o=$("#b"+(layer^1)),im=g.bg||g.cover;
  n.style.backgroundImage=im?'url("'+im+'")':grad(g.hue);n.style.filter=im&&!g.bg?"blur(18px) saturate(1.3) brightness(.8)":"saturate(1.15)";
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
  setTimeout(function(){if(c)c.classList.remove("go");if(window.Native){if(em){var rr=Native.launchEmu(g.emu.pkg,g.emu.mode||"view",g.rom.uri,g.rom.path||"",g.emu.comp||"",g.emu.extra||"");if(rr!=="ok")toast("Emulador: "+rr)}else if(!Native.launch(p))toast("App não encontrado");render();return}
    if(/^[a-z][a-z0-9+.-]*:\/\//i.test(p))location.href=p;
    else location.href="intent:#Intent;action=android.intent.action.MAIN;category=android.intent.category.LAUNCHER;package="+p+";end";
    render()},280)}
function openEdit(id){editing=id;tmp={};var g=id?find(id):{name:"",pkg:"",hue:Math.floor(Math.random()*360),fav:false,cover:"",bg:""};
  $("#sh").textContent=id?"Editar jogo":"Novo jogo";$("#fn").value=g.name;$("#fp").value=g.pkg;$("#fh").value=g.hue;$("#ff").checked=!!g.fav;
  $("#bc").classList.toggle("ok",!!g.cover);$("#bb").classList.toggle("ok",!!g.bg);
  $("#bc").textContent=g.cover?"Capa definida ✓":"Escolher capa";$("#bb").textContent=g.bg?"Fundo definido ✓":"Escolher fundo";
  fillEmu(g);$("#bd").style.display=id?"":"none";$("#sheet").classList.add("open")}
function closeEdit(){$("#sheet").classList.remove("open")}
$("#bx").onclick=closeEdit;$("#sheet").addEventListener("click",function(e){if(e.target.id==="sheet")closeEdit()});
$("#bc").onclick=function(){$("#fc").click()};$("#bb").onclick=function(){$("#fg").click()};
function shrink(file,mw,mh,cb){var r=new FileReader();r.onload=function(){var im=new Image();im.onload=function(){var k=Math.min(1,mw/im.width,mh/im.height),c=document.createElement("canvas");c.width=Math.round(im.width*k);c.height=Math.round(im.height*k);c.getContext("2d").drawImage(im,0,0,c.width,c.height);cb(c.toDataURL("image/jpeg",.8))};im.src=r.result};r.readAsDataURL(file)}
$("#fc").onchange=function(){var f=this.files[0];if(f)shrink(f,520,780,function(d){tmp.cover=d;$("#bc").textContent="Capa pronta ✓";$("#bc").classList.add("ok")})};
$("#fg").onchange=function(){var f=this.files[0];if(f)shrink(f,1500,1500,function(d){tmp.bg=d;$("#bb").textContent="Fundo pronto ✓";$("#bb").classList.add("ok")})};
$("#bs").onclick=function(){var n=$("#fn").value.trim();if(!n){toast("Dê um nome ao jogo");return}
  var g=editing?find(editing):{id:"g"+Date.now(),plays:0,last:0,cover:"",bg:""};
  g.name=n;g.pkg=$("#fp").value.trim();g.hue=+$("#fh").value;g.fav=$("#ff").checked;
  if(tmp.cover)g.cover=tmp.cover;if(tmp.bg)g.bg=tmp.bg;readEmu(g);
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
function frame(t){cx.clearRect(0,0,W,H);
  P.forEach(function(q){q.y-=q.v*16;q.x+=q.s*16+Math.sin(t/2000+q.p)*.0003;if(q.y<-.02){q.y=1.02;q.x=Math.random()}
    cx.globalAlpha=q.a*(.6+.4*Math.sin(t/900+q.p));cx.fillStyle="hsl("+hue+",90%,72%)";cx.shadowColor="hsl("+hue+",90%,60%)";cx.shadowBlur=10;
    cx.beginPath();cx.arc(q.x*W,q.y*H,q.r*(window.devicePixelRatio||1),0,6.283);cx.fill()});
  if(!rm)requestAnimationFrame(frame)}
requestAnimationFrame(frame);
var isApp=!!window.Native,found=[],q=[],tot=0,okc=0;
function hash(s){var h=0;for(var i=0;i<s.length;i++)h=(h*31+s.charCodeAt(i))|0;return h}
function sm(o){$("#msheet").classList.toggle("open",o)}
$("#mn").onclick=function(){$("#mk").value=localStorage.getItem("bp_key")||"";sm(true)};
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
  if(!k){$("#ms").textContent="Cole sua chave do SteamGridDB.";return}
  localStorage.setItem("bp_key",k);q=games.filter(function(g){return!g.cover&&g.pkg}).map(function(g){return g.id});tot=q.length;okc=0;
  if(!q.length){$("#ms").textContent="Todos os jogos já têm capa.";return}nx()};
function nx(){if(!q.length){$("#ms").textContent="Concluído: "+okc+" de "+tot+" capas.";save();sel=null;render();return}
  var g=find(q[0]);$("#ms").textContent="Buscando "+g.name+" ("+(tot-q.length+1)+"/"+tot+")…";Native.cover(g.id,g.name,localStorage.getItem("bp_key"))}
window.onCover=function(id,c,err){var g=find(id);if(g&&c){g.cover=c;okc++}q.shift();save();
  if(err&&/chave/.test(err)){q=[];$("#ms").textContent="Chave inválida.";return}nx()};
var PRE={ppsspp:{pkg:"org.ppsspp.ppsspp",mode:"view",comp:"",extra:""},nether:{pkg:"xyz.aethersx2.android",mode:"extra",comp:"xyz.aethersx2.android.EmulationActivity",extra:"bootPath"},duck:{pkg:"com.github.stenzek.duckstation",mode:"extra",comp:"com.github.stenzek.duckstation.EmulationActivity",extra:"bootPath"}};
function showAdv(){$("#fadv").style.display=$("#fem").value==="extra"?"block":"none"}
function fillEmu(g){var e=g.emu||{};$("#fe").value=e.preset||"";$("#fep").value=e.pkg||"";$("#fem").value=e.mode||"view";$("#fec").value=e.comp||"";$("#fex").value=e.extra||"";tmp.rom=g.rom||null;$("#br").textContent=g.rom?"Jogo: "+g.rom.name+" ✓":"Escolher disco/jogo";showAdv()}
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
    $("#fe").value=k;$("#fep").value=i.p;if(PRE[k]){$("#fem").value=PRE[k].mode;$("#fec").value=PRE[k].comp;$("#fex").value=PRE[k].extra}showAdv()})};
function setRom(r){tmp.rom=r;$("#br").textContent="Jogo: "+r.name+" ✓"}
$("#br").onclick=function(){if(!isApp){toast("Disponível só no app Android");return}
  var fn=Native.folderName();if(!fn){Native.pickFolder();return}
  var r;try{r=JSON.parse(Native.listRoms())}catch(e){r=[]}
  r.sort(function(a,b){return a.name.localeCompare(b.name)});
  openList("Pasta: "+fn,r.map(function(x){return{n:x.name,u:x.uri,p:x.path}}),function(i){setRom({uri:i.u,path:i.p,name:i.n})},
    [{t:"Trocar pasta",f:function(){$("#lsheet").classList.remove("open");Native.pickFolder()}},{t:"Arquivo avulso",f:function(){$("#lsheet").classList.remove("open");Native.pickRom()}}])};
window.onFolder=function(){toast("Pasta salva");$("#br").click()};
function step(d){var l=list(),i=l.map(function(g){return g.id}).indexOf(sel),j=i+d;if(i<0||j<0||j>=l.length)return;pick(l[j].id,true)}
$("#bprev").onclick=function(){step(-1)};$("#bnext").onclick=function(){step(1)};
window.onRom=function(uri,path,name){tmp.rom={uri:uri,path:path,name:name};$("#br").textContent="Jogo: "+name+" ✓"};
function readEmu(g){var pk=$("#fep").value.trim();g.emu=pk?{preset:$("#fe").value,pkg:pk,mode:$("#fem").value,comp:$("#fec").value.trim(),extra:$("#fex").value.trim()}:null;g.rom=pk?(tmp.rom||null):null}
if(isApp&&!games.length)setTimeout(function(){$("#mn").click()},400);
render();
})();
</script>
</body>
</html>
EOF_FILE
