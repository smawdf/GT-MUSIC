package com.yg.gt_listen

import android.annotation.SuppressLint
import android.content.Context
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.webkit.CookieManager
import android.webkit.JavascriptInterface
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject

/**
 * Resolve a Lanzou share in a hidden WebView and return its verified download
 * session to the Dart downloader. No intermediate /file/ HTML is returned.
 * All WebView calls, callbacks and the one Flutter reply run on the main thread.
 */
internal class LanzouDownload(
    context: Context,
    private val reply: MethodChannel.Result?,
) {
    private val handler = Handler(Looper.getMainLooper())
    private val appContext = context.applicationContext
    private var view: WebView? = null
    private var resultSent = false
    private var destroyed = false
    private val timeout = Runnable { finish(null) }

    // Keep one poll alive across navigations instead of scheduling one per page.
    private val poll = object : Runnable {
        override fun run() {
            val web = view ?: return
            if (!destroyed) {
                web.evaluateJavascript(POLL_SCRIPT, null)
                handler.postDelayed(this, 300)
            }
        }
    }

    /** Cancel native work and reply exactly once. */
    fun cancel() {
        if (Looper.myLooper() == Looper.getMainLooper()) {
            finish(null)
        } else {
            handler.post { finish(null) }
        }
    }

    private fun finish(session: Map<String, String>?) {
        if (resultSent) return
        resultSent = true
        handler.removeCallbacksAndMessages(null)
        destroyed = true
        val old = view
        view = null
        if (old != null) {
            old.stopLoading()
            old.webViewClient = WebViewClient()
            old.removeJavascriptInterface(BRIDGE)
            old.destroy()
        }
        runCatching { reply?.success(session) }
    }

    private fun accept(candidate: String?) {
        if (resultSent || destroyed || candidate.isNullOrBlank()) return
        val parsed = runCatching { Uri.parse(candidate) }.getOrNull() ?: return
        if (parsed.scheme != "https" || !parsed.isHierarchical) return
        val host = parsed.host?.lowercase().orEmpty()
        if (host != "wwbfc.lanzoue.com" && !host.endsWith(".lanosso.com") && !host.endsWith(".dmpdmp.com")) return
        val path = parsed.path.orEmpty()
        // Intermediate /file/ and verification HTML are not downloads. Only
        // hand over a final APK URL carrying its session query and cookies.
        val downloadHost = host.endsWith(".lanosso.com") || host.endsWith(".dmpdmp.com")
        val finalPath = path.endsWith(".apk", ignoreCase = true) ||
            parsed.getQueryParameter("fn").orEmpty().endsWith(".apk", ignoreCase = true)
        if (!downloadHost || !finalPath || parsed.query.isNullOrBlank()) return
        // Final CDN requests can be signed by URL alone (no cookies). Keep
        // whatever jar applies to this host; the Dart client only adds a
        // Cookie header when non-empty. Never reject a valid final APK just
        // because the CDN did not issue cookies.
        val cookies = CookieManager.getInstance().getCookie(candidate).orEmpty()
        finish(mapOf("url" to candidate, "cookie" to cookies))
    }

    private inner class SessionBridge {
        @JavascriptInterface
        fun ready(url: String?) {
            handler.post { accept(url) }
        }
    }

    @SuppressLint("SetJavaScriptEnabled")
    fun start(url: String, code: String) {
        if (resultSent || destroyed) return
        if (!url.startsWith("https://") || code.isBlank()) {
            finish(null)
            return
        }
        handler.postDelayed(timeout, TIMEOUT_MS)
        try {
            val web = WebView(appContext)
            view = web
            web.settings.apply {
                allowFileAccess = false
                allowContentAccess = false
                javaScriptEnabled = true
                domStorageEnabled = true
                userAgentString = BROWSER_UA
            }
            val cookies = CookieManager.getInstance()
            cookies.setAcceptCookie(true)
            cookies.setAcceptThirdPartyCookies(web, true)
            web.addJavascriptInterface(SessionBridge(), BRIDGE)
            web.webViewClient = object : WebViewClient() {
                override fun onPageFinished(v: WebView, page: String) {
                    if (resultSent || destroyed || v !== view) return
                    v.evaluateJavascript(formScript(code), null)
                }

                override fun shouldInterceptRequest(
                    v: WebView,
                    request: WebResourceRequest,
                ): WebResourceResponse? {
                    // Runs on a WebView worker thread: never touch the reply or
                    // WebView here. Post the validated URL to the main thread.
                    val candidate = request.url?.toString()
                    handler.post { if (v === view) accept(candidate) }
                    return null
                }

                override fun shouldOverrideUrlLoading(
                    v: WebView,
                    request: WebResourceRequest,
                ): Boolean {
                    val target = request.url?.toString().orEmpty()
                    if (isFinalApk(target)) {
                        accept(target)
                        return true
                    }
                    return !target.startsWith("https://")
                }
            }
            web.loadUrl(url)
            handler.post(poll)
        } catch (_: Throwable) {
            finish(null)
        }
    }

    private fun isFinalApk(target: String): Boolean = runCatching {
        val u = Uri.parse(target)
        u.scheme == "https" &&
            u.host.orEmpty().lowercase().let { it.endsWith(".lanosso.com") || it.endsWith(".dmpdmp.com") } &&
            (u.path.orEmpty().endsWith(".apk", ignoreCase = true) ||
                u.getQueryParameter("fn").orEmpty().endsWith(".apk", ignoreCase = true)) &&
            !u.query.isNullOrBlank()
    }.getOrDefault(false)

    private fun formScript(code: String): String = """
        (function(){
          if (!document.getElementById('pwd') || window.gtSubmitting) return;
          window.gtSubmitting = true;
          const field = document.getElementById('pwd');
          const setter = Object.getOwnPropertyDescriptor(
            HTMLInputElement.prototype, 'value').set;
          setter.call(field, ${JSONObject.quote(code)});
          field.dispatchEvent(new Event('input', {bubbles:true}));
          field.dispatchEvent(new Event('change', {bubbles:true}));
          const button = document.querySelector('#passwddiv .passwddiv-btn');
          if (button) button.click();
        })();
    """.trimIndent()

    private companion object {
        const val BRIDGE = "gtLanzou"
        const val TIMEOUT_MS = 45_000L
        const val BROWSER_UA =
            "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"

        // Execute the site's own scripts for the password, /file/ check and
        // final download. Never run the apk link as a page or fetch /file/
        // with Dart: those responses are HTML, not the APK.
        val POLL_SCRIPT = """
            (function(){
              if (window.gtClickPending) return;
              const bridge = window.gtLanzou;
              const report = (u) => {
                if (u && u.search &&
                    (u.pathname.toLowerCase().endsWith('.apk') ||
                     (u.searchParams.get('fn') || '').toLowerCase().endsWith('.apk'))) {
                  bridge.ready(u.href);
                  return true;
                }
                return false;
              };
              const goLink = document.querySelector('#go a[href]');
              if (goLink && report(new URL(goLink.href, location.href))) return;
              const down = document.getElementById('downajax');
              if (down) {
                const link = down.querySelector('a[href*="/file/"]');
                if (link) {
                  // A new link goes through the intermediate /file/ HTML page.
                  // Navigate it inside this WebView and use the page's own
                  // verification controls. A redirect to .apk is captured by
                  // the native client with the active jar's session cookies.
                  window.gtClickPending = true;
                  location.href = link.href;
                  setTimeout(()=>window.gtClickPending=false, 1200);
                  return;
                }
              }
              const compact = document.getElementById('ddown');
              if (compact && compact.href && compact.href.includes('/tp/') && !location.hostname.endsWith('.dmpdmp.com') && !location.hostname.endsWith('.lanosso.com')) {
                window.gtClickPending = true;
                location.href = compact.href;
                setTimeout(()=>window.gtClickPending=false, 1200);
                return;
              }
              // The /file/ verification page was loaded. Its DOM is visible
              // once the external loader is dismissed; click the real control.
              if (/\/file\//.test(location.pathname)) {
                const button = document.querySelector('#sub [onclick], #go [onclick], #sub2 [onclick]');
                if (button && document.getElementById('load2')?.style.display === 'none') {
                  button.click();
                }
              }
            })();
        """.trimIndent()
    }
}
