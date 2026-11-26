package com.rohandas.hyprhand_mobile

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import org.json.JSONArray
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** The rig the commands widget talks to, mirrored from the app's session.
 *  The token is encrypted with an Android Keystore key, like the app's own. */
object WidgetStore {
    data class Session(val url: String, val label: String, val token: String)
    data class Command(val id: Int, val label: String, val cmd: String)

    private const val ALIAS = "hyprhand_widget"
    private fun prefs(c: Context) = c.getSharedPreferences("commands_widget", Context.MODE_PRIVATE)

    fun save(c: Context, url: String, label: String, token: String) {
        val p = prefs(c)
        val sameRig = p.getString("url", null) == url
        p.edit().apply {
            putString("url", url)
            putString("label", label)
            putString("token", encrypt(token) ?: return)
            if (!sameRig) remove("commands")
            remove("status")
        }.apply()
    }

    fun session(c: Context): Session? {
        val p = prefs(c)
        val url = p.getString("url", null) ?: return null
        val token = p.getString("token", null)?.let(::decrypt) ?: return null
        return Session(url, p.getString("label", null) ?: url, token)
    }

    fun label(c: Context): String? = prefs(c).getString("label", null)

    /** Drops the session if it belongs to [url] (logged out, expired, forgotten). */
    fun forget(c: Context, url: String) {
        if (prefs(c).getString("url", null) == url) prefs(c).edit().clear().apply()
    }

    fun commands(c: Context): List<Command> = try {
        parse(JSONArray(prefs(c).getString("commands", null) ?: "[]"))
    } catch (_: Exception) {
        emptyList()
    }

    fun setCommands(c: Context, a: JSONArray) =
        prefs(c).edit().putString("commands", a.toString()).remove("status").apply()

    fun status(c: Context): String? = prefs(c).getString("status", null)
    fun setStatus(c: Context, s: String?) = prefs(c).edit().putString("status", s).apply()

    fun parse(a: JSONArray) = (0 until a.length()).map {
        val o = a.getJSONObject(it)
        Command(o.optInt("id"), o.optString("label"), o.optString("cmd"))
    }

    private fun key(): SecretKey {
        val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (ks.getKey(ALIAS, null) as? SecretKey)?.let { return it }
        val g = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        g.init(
            KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .build()
        )
        return g.generateKey()
    }

    private fun encrypt(s: String): String? = try {
        val ci = Cipher.getInstance("AES/GCM/NoPadding").apply { init(Cipher.ENCRYPT_MODE, key()) }
        Base64.encodeToString(ci.iv + ci.doFinal(s.toByteArray()), Base64.NO_WRAP)
    } catch (_: Exception) {
        null
    }

    private fun decrypt(s: String): String? = try {
        val b = Base64.decode(s, Base64.NO_WRAP)
        val ci = Cipher.getInstance("AES/GCM/NoPadding")
        ci.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, b, 0, 12))
        String(ci.doFinal(b, 12, b.size - 12))
    } catch (_: Exception) {
        null // keystore reset: the app logs in again and re-syncs
    }
}

class RigError(val code: Int, message: String) : Exception(message)

/** Minimal blocking client for the two endpoints the widget needs. */
class WidgetRig(private val s: WidgetStore.Session) {
    fun commands(): JSONArray = JSONArray(send("GET", "/commands", null))

    /** Returns the rig's status text for the run. */
    fun run(id: Int): String {
        val j = JSONObject(send("POST", "/commands/run", JSONObject().put("id", id).toString()))
        if (!j.optBoolean("ok")) throw RigError(0, j.optString("error", j.optString("detail", "The rig refused that")))
        return j.optString("status", "done")
    }

    private fun send(method: String, path: String, body: String?): String {
        val con = URL(s.url.trimEnd('/') + path).openConnection() as HttpURLConnection
        try {
            con.requestMethod = method
            con.connectTimeout = 5000
            con.readTimeout = 8000
            // The server's cookie is marked Secure, so it is carried by hand.
            con.setRequestProperty("Cookie", "hyprhand_session=${s.token}")
            if (body != null) {
                con.doOutput = true
                con.setRequestProperty("Content-Type", "application/json")
                con.outputStream.use { it.write(body.toByteArray()) }
            }
            val code = con.responseCode
            val text = (if (code < 400) con.inputStream else con.errorStream)
                ?.bufferedReader()?.use { it.readText() } ?: ""
            if (code == 401) throw RigError(401, "Session expired")
            if (code >= 400) throw RigError(code, "HTTP $code")
            return text
        } finally {
            con.disconnect()
        }
    }
}
