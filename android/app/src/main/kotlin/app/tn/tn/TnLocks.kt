package app.tn.tn

import android.content.SharedPreferences
import org.json.JSONObject

/** Locked chats and folders, mirrored by the app for the widgets. */
class TnLocks private constructor(
    private val chats: Set<String>,
    private val folders: Set<String>,
) {
    fun isLocked(chat: JSONObject): Boolean =
        chats.contains(chat.optString("id")) ||
            folders.contains(chat.optString("folderId"))

    companion object {
        fun read(prefs: SharedPreferences): TnLocks = try {
            val json = JSONObject(prefs.getString("flutter.tn-locked-ids", null) ?: "{}")
            TnLocks(ids(json, "chats"), ids(json, "folders"))
        } catch (_: Exception) {
            TnLocks(emptySet(), emptySet())
        }

        private fun ids(json: JSONObject, key: String): Set<String> {
            val list = json.optJSONArray(key) ?: return emptySet()
            return (0 until list.length()).map { list.optString(it) }.toSet()
        }
    }
}
