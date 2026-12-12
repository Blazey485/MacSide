package com.macside.android

import android.graphics.Color
import android.os.Bundle
import android.view.ViewGroup
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.FrameLayout
import android.widget.ProgressBar
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.OnBackPressedCallback
import androidx.lifecycle.lifecycleScope
import java.io.ByteArrayInputStream
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import kotlinx.coroutines.launch
import org.json.JSONObject
import org.json.JSONTokener

/**
 * Full-screen WebView hosting the real MacSide panel from the configured
 * Mac (`{baseUrl}/`), behaving identically to the browser panel.
 *
 * Token sync (both ways, using the panel's localStorage key "macside.token"):
 *  (a) Native -> panel: shouldInterceptRequest for /panel.js fetches the
 *      original JS directly and prepends
 *      `try{localStorage.setItem('macside.token',<token>)}catch(e){}` so the
 *      panel starts signed in with the encrypted-at-rest native token.
 *  (b) Panel -> native: onPageFinished reads localStorage macside.token and,
 *      if it is non-empty and different, saves it back into the native
 *      profile. (Known edge: a token changed inside the panel during a
 *      session is only picked up here at page load — see android/README.md.)
 */
class PanelActivity : ComponentActivity() {

    private val store by lazy { ConfigStore(applicationContext) }

    private lateinit var webView: WebView
    private lateinit var progressBar: ProgressBar

    @Volatile
    private var currentToken: String = ""

    @Volatile
    private var baseUrl: String = ""

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        webView = WebView(this).apply {
            setBackgroundColor(Color.rgb(9, 13, 18))
            layoutParams = FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT
            )
            settings.javaScriptEnabled = true
            settings.domStorageEnabled = true
            settings.mediaPlaybackRequiresUserGesture = false
            settings.loadWithOverviewMode = true
            settings.useWideViewPort = true
            webViewClient = panelWebViewClient
        }
        progressBar = ProgressBar(
            this,
            null,
            android.R.attr.progressBarStyleHorizontal
        ).apply {
            layoutParams = FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT
            )
            max = 100
            progress = 0
        }

        val container = FrameLayout(this).apply {
            setBackgroundColor(Color.rgb(9, 13, 18))
            addView(webView)
            addView(progressBar)
        }
        setContentView(container)

        onBackPressedDispatcher.addCallback(
            this,
            object : OnBackPressedCallback(true) {
                override fun handleOnBackPressed() {
                    // Handle WebView back navigation; only leave the panel
                    // when there is nothing to go back to.
                    if (::webView.isInitialized && webView.canGoBack()) {
                        webView.goBack()
                    } else {
                        isEnabled = false
                        onBackPressedDispatcher.onBackPressed()
                    }
                }
            }
        )

        lifecycleScope.launch {
            val config = store.snapshot()
            baseUrl = config.baseUrl.trimEnd('/')
            currentToken = config.token
            if (baseUrl.isBlank()) {
                Toast.makeText(
                    this@PanelActivity,
                    "Set the server URL on the MacSide home screen first.",
                    Toast.LENGTH_LONG
                ).show()
                finish()
                return@launch
            }
            webView.loadUrl("$baseUrl/")
        }
    }

    private val panelWebViewClient = object : WebViewClient() {

        override fun shouldInterceptRequest(
            view: WebView,
            request: WebResourceRequest
        ): WebResourceResponse? {
            val url = request.url ?: return null
            if (url.path?.endsWith("/panel.js") != true) return null

            val token = currentToken
            val prefix =
                "try{localStorage.setItem('macside.token',${JSONObject.quote(token)})}catch(e){}\n"
            return try {
                val connection = URL(url.toString()).openConnection() as HttpURLConnection
                try {
                    connection.requestMethod = "GET"
                    connection.connectTimeout = 10_000
                    connection.readTimeout = 30_000
                    connection.useCaches = false
                    if (connection.responseCode !in 200..299) {
                        return null
                    }
                    val original = connection.inputStream.readBytes()
                    val combined = prefix.toByteArray(Charsets.UTF_8) + original
                    WebResourceResponse(
                        "application/javascript",
                        "UTF-8",
                        ByteArrayInputStream(combined)
                    )
                } finally {
                    connection.disconnect()
                }
            } catch (_: IOException) {
                null
            } catch (_: Exception) {
                null
            }
        }

        override fun onPageFinished(view: WebView, url: String?) {
            super.onPageFinished(view, url)
            if (::progressBar.isInitialized) {
                progressBar.progress = 100
                progressBar.visibility = android.view.View.GONE
            }
            syncTokenFromWebView(view)
        }

        override fun onReceivedError(
            view: WebView,
            request: WebResourceRequest,
            error: WebResourceError
        ) {
            super.onReceivedError(view, request, error)
            if (!request.isForMainFrame) return
            val where = baseUrl.ifBlank { "your Mac" }
            Toast.makeText(
                this@PanelActivity,
                "Cannot reach MacSide at $where — is the Mac on and on this Wi-Fi?",
                Toast.LENGTH_LONG
            ).show()
            val html = """
                <!doctype html><meta name="viewport" content="width=device-width,initial-scale=1">
                <body style="background:#090d12;color:#e6edf3;font-family:sans-serif;padding:24px">
                <h2>Cannot reach your Mac</h2>
                <p>MacSide is not reachable at ${escapeHtml(where)}.</p>
                <p>Check that the Mac is awake, MacSide is running there, and this
                phone is on the same Wi-Fi. Then press Back and try Open Panel again.</p>
                </body>
            """.trimIndent()
            view.loadDataWithBaseURL(null, html, "text/html", "UTF-8", null)
        }
    }

    /** Direction (b): panel localStorage -> native encrypted profile. */
    private fun syncTokenFromWebView(view: WebView) {
        view.evaluateJavascript(
            "(function(){try{return localStorage.getItem('macside.token')||'';}catch(e){return '';}})()"
        ) { result ->
            val newToken = parseJsStringResult(result)
            // Never clear the native token based on an empty/unreadable read
            // (e.g. an error page): only a real, different token is synced.
            if (newToken.isNullOrEmpty() || newToken == currentToken) return@evaluateJavascript
            currentToken = newToken
            lifecycleScope.launch {
                store.saveToken(newToken)
            }
        }
    }

    private fun parseJsStringResult(result: String?): String? {
        if (result.isNullOrEmpty() || result == "null") return null
        return try {
            JSONTokener(result).nextValue() as? String
        } catch (_: Exception) {
            null
        }
    }

    private fun escapeHtml(text: String): String =
        text.replace("&", "&amp;")
            .replace("<", "&lt;")
            .replace(">", "&gt;")
            .replace("\"", "&quot;")

    override fun onDestroy() {
        if (::webView.isInitialized) {
            webView.stopLoading()
            webView.destroy()
        }
        super.onDestroy()
    }
}
