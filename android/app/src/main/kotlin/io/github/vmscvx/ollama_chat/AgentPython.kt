package io.github.vmscvx.ollama_chat

import android.content.Context
import android.graphics.Bitmap
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.webkit.JavascriptInterface
import android.webkit.RenderProcessGoneDetail
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayInputStream
import java.io.FileNotFoundException
import org.json.JSONObject

internal class AgentPython(private val context: Context) {
    private val handler = Handler(Looper.getMainLooper())
    private var webView: WebView? = null
    private var session: String? = null
    private var pending: Pending? = null
    private var ready = false
    private var nextRequest = 0
    private val timeout = Runnable { close(failure = "Выполнение Python превысило лимит времени.") }

    private data class Pending(val id: String, val code: String, val result: MethodChannel.Result)

    fun run(sessionId: String, code: String, result: MethodChannel.Result) {
        if (code.length > 24000 || pending != null) {
            result.error("PYTHON_BUSY", "Python занят или скрипт превышает лимит.", null)
            return
        }
        val starting = session != sessionId || webView == null
        if (starting) {
            close()
            session = sessionId
        }
        pending = Pending((++nextRequest).toString(), code, result)
        handler.postDelayed(timeout, if (starting) 45000L else 15000L)
        if (starting) {
            try {
                webView = createView()
                webView?.loadUrl(ENTRY)
            } catch (_: RuntimeException) {
                close(failure = "Для запуска Python нужен актуальный Android System WebView.")
            }
        } else if (ready) {
            sendCode()
        }
    }

    fun close(sessionId: String? = null, failure: String? = null) {
        if (sessionId != null && sessionId != session) return
        handler.removeCallbacks(timeout)
        val current = pending
        pending = null
        ready = false
        session = null
        val view = webView
        webView = null
        view?.removeJavascriptInterface("OllamaPython")
        view?.stopLoading()
        view?.destroy()
        if (failure != null) {
            current?.result?.error("PYTHON_SESSION", failure, null)
        } else {
            current?.result?.error("PYTHON_STOPPED", "Выполнение Python остановлено.", null)
        }
    }

    private fun sendCode() {
        val current = pending ?: return
        val script = "globalThis.runAgentPython(${JSONObject.quote(current.id)}, ${JSONObject.quote(current.code)})"
        webView?.evaluateJavascript(script, null)
    }

    @Suppress("SetJavaScriptEnabled")
    private fun createView(): WebView = WebView(context).apply {
        settings.javaScriptEnabled = true
        settings.allowFileAccess = false
        settings.allowContentAccess = false
        settings.domStorageEnabled = false
        settings.javaScriptCanOpenWindowsAutomatically = false
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            settings.safeBrowsingEnabled = false
        }
        addJavascriptInterface(Bridge(this), "OllamaPython")
        webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest) = true

            override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest): WebResourceResponse {
                return serve(request.url, request.method)
            }

            override fun onPageStarted(view: WebView, url: String, favicon: Bitmap?) {
                if (url != ENTRY && view === webView) close(failure = "Заблокирован переход из песочницы.")
            }

            override fun onReceivedError(view: WebView, request: WebResourceRequest, error: WebResourceError) {
                if (view === webView && request.isForMainFrame) {
                    close(failure = "Android WebView не смог загрузить локальную среду Python.")
                }
            }

            override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
                if (view === webView) close(failure = "Android остановил среду Python. Возможно, не хватило памяти.")
                return true
            }
        }
    }

    private inner class Bridge(private val owner: WebView) {
        @JavascriptInterface
        fun ready() {
            handler.post {
                if (owner !== webView || this@AgentPython.ready) return@post
                // Bundled packages are loaded. Block WebView network loads before sending code.
                owner.settings.blockNetworkLoads = true
                this@AgentPython.ready = true
                sendCode()
            }
        }

        @JavascriptInterface
        fun fail(message: String) {
            handler.post {
                if (owner === webView) close(failure = message.take(4000))
            }
        }

        @JavascriptInterface
        fun finish(id: String, payload: String) {
            handler.post {
                val current = pending
                if (owner !== webView || current == null || current.id != id) return@post
                if (payload.length > 196608) {
                    close(failure = "Результат Python превышает лимит размера.")
                    return@post
                }
                handler.removeCallbacks(timeout)
                pending = null
                current.result.success(payload)
            }
        }
    }

    private fun serve(uri: Uri, method: String): WebResourceResponse {
        val path = uri.path ?: ""
        if (method != "GET" || uri.scheme != "https" || uri.authority != HOST ||
            !PATH.matches(path) || uri.query != null) {
            return denied()
        }
        val mime = when (path.substringAfterLast('.')) {
            "html" -> "text/html"
            "mjs", "js" -> "text/javascript"
            "json" -> "application/json"
            "wasm" -> "application/wasm"
            "py" -> "text/plain"
            else -> "application/octet-stream"
        }
        return try {
            WebResourceResponse(
                mime, null, 200, "OK",
                mapOf(
                    "Content-Security-Policy" to CSP,
                    "X-Content-Type-Options" to "nosniff",
                    "Cache-Control" to "no-store"
                ),
                context.assets.open("agent_python$path")
            )
        } catch (_: FileNotFoundException) {
            denied()
        }
    }

    private fun denied() = WebResourceResponse(
        "text/plain", "utf-8", 403, "Forbidden",
        emptyMap<String, String>(), ByteArrayInputStream(ByteArray(0))
    )

    companion object {
        private const val HOST = "ollama-python.invalid"
        private const val ENTRY = "https://$HOST/index.html"
        private val PATH = Regex("/(?:runtime/)?[a-zA-Z0-9_][a-zA-Z0-9._-]*")
        private const val CSP = "default-src 'none'; script-src 'self' 'wasm-unsafe-eval'; " +
            "connect-src 'self'; worker-src 'self'; frame-src 'none'; " +
            "base-uri 'none'; form-action 'none'"
    }
}
