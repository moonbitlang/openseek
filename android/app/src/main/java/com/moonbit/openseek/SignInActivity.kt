package com.moonbit.openseek

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.browser.auth.AuthTabIntent
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.core.net.toUri
import androidx.core.view.WindowCompat
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.Executors

/** Keeps the browser flow separate from the conversation WebView and its Back stack. */
class SignInActivity : ComponentActivity() {
    private var flow: BrowserSignIn? = null
    private var statusMessageRes by mutableIntStateOf(R.string.complete_sign_in_browser)

    /** Set once the code is being redeemed; later returns change nothing. */
    private var redeeming = false
    private val executor = Executors.newSingleThreadExecutor()

    /** The browser closed without returning this flow's answer in its result. */
    private var closed = false
    private val browser = AuthTabIntent.registerActivityResultLauncher(this) { result ->
        val answer = if (result.resultCode == AuthTabIntent.RESULT_OK) {
            flow?.answer(result.resultUri?.toString())
        } else {
            null
        }
        if (answer != null) deliver(answer) else closed = true
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        val themeOverride = intent.getStringExtra(EXTRA_THEME_OVERRIDE).orEmpty()
        setContent {
            val darkTheme = isConsoleDarkTheme(themeOverride)
            SideEffect {
                val controller = WindowCompat.getInsetsController(window, window.decorView)
                controller.isAppearanceLightStatusBars = !darkTheme
                controller.isAppearanceLightNavigationBars = !darkTheme
            }
            MoonBitTheme(darkTheme = darkTheme) {
                Surface(
                    modifier = Modifier.fillMaxSize(),
                    color = MaterialTheme.colorScheme.background,
                ) {
                    Column(
                        modifier = Modifier
                            .fillMaxSize()
                            .padding(32.dp),
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(16.dp, Alignment.CenterVertically),
                    ) {
                        CircularProgressIndicator(modifier = Modifier.size(32.dp), strokeWidth = 3.dp)
                        Text(
                            text = stringResource(statusMessageRes),
                            style = MaterialTheme.typography.bodyLarge,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                            textAlign = TextAlign.Center,
                        )
                    }
                }
            }
        }
        if (savedInstanceState != null || intent.data != null) {
            // The process no longer holds the old flow's state and verifier.
            fail(getString(R.string.sign_in_interrupted))
            return
        }
        val method = SignInMethod.fromExtra(intent.getStringExtra(EXTRA_METHOD))
        val pending = BrowserSignIn(ConsoleOrigin.ORIGIN, packageName, method)
        flow = pending
        try {
            AuthTabIntent.Builder().build().launch(browser, pending.startUri.toUri(), packageName)
        } catch (_: ActivityNotFoundException) {
            fail(getString(R.string.install_browser_sign_in))
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        flow?.answer(intent.data?.toString())?.let(::deliver)
    }

    /**
     * The Custom Tabs fallback closes with RESULT_CANCELED, and its return URL
     * arrives through onNewIntent. A stopped activity starts, and so receives
     * that result, before its new intent; both precede this resume.
     */
    override fun onResume() {
        super.onResume()
        if (closed && !redeeming && !isFinishing) {
            setResult(Activity.RESULT_CANCELED)
            finish()
        }
    }

    private fun exchange(code: String, verifier: String): String {
        val connection = URL("${ConsoleOrigin.ORIGIN}/v2/auth/account/exchange").openConnection() as HttpURLConnection
        try {
            connection.requestMethod = "POST"
            connection.instanceFollowRedirects = false
            connection.connectTimeout = 30_000
            connection.readTimeout = 30_000
            connection.doOutput = true
            connection.setRequestProperty("Content-Type", "application/json")
            val body = JSONObject().put("code", code).put("code_verifier", verifier).toString()
            connection.outputStream.use { it.write(body.toByteArray(Charsets.UTF_8)) }
            check(connection.responseCode == 200) { "Sign-in answered HTTP ${connection.responseCode}. Please try again." }
            val account = JSONObject(connection.inputStream.bufferedReader().use { it.readText() })
            val user = account.getJSONObject("user")
            require(account.getString("token").isNotEmpty() && user.getString("user_id").isNotEmpty())
            user.getString("login")
            user.getString("avatar_url")
            return account.toString()
        } finally {
            connection.disconnect()
        }
    }

    /** Runs once the browser has returned, with this activity in the foreground. */
    private fun deliver(answer: Result<String>) {
        if (redeeming) return
        val pending = flow ?: return
        answer.fold(
            onSuccess = { code ->
                redeeming = true
                statusMessageRes = R.string.signing_in
                executor.execute {
                    val account = runCatching { exchange(code, pending.verifier) }
                    runOnUiThread {
                        if (!isFinishing) account.fold(
                            onSuccess = { setResult(Activity.RESULT_OK, Intent().putExtra("account", it)); finish() },
                            onFailure = { fail(it.message ?: getString(R.string.sign_in_failed)) },
                        )
                    }
                }
            },
            onFailure = { fail(it.message ?: getString(R.string.sign_in_failed)) },
        )
    }

    private fun fail(message: String) {
        setResult(Activity.RESULT_FIRST_USER, Intent().putExtra("error", message))
        finish()
    }

    override fun onDestroy() {
        executor.shutdownNow()
        super.onDestroy()
    }

    companion object {
        const val EXTRA_METHOD = "method"
        const val EXTRA_THEME_OVERRIDE = "themeOverride"
    }
}
