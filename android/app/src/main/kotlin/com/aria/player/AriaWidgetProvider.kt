package com.aria.player

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.media.AudioManager
import android.view.KeyEvent
import android.widget.RemoteViews

/**
 * The last thing the app told us about playback.
 *
 * Dart pushes this over a method channel whenever the track or the transport
 * state changes, and it is persisted so the widget still draws after the
 * process has been killed.
 */
internal object AriaWidgetState {
    private const val PREFS = "aria_widget"
    private const val KEY_TITLE = "title"
    private const val KEY_ARTIST = "artist"
    private const val KEY_PLAYING = "playing"

    var title: String = ""
        private set
    var artist: String = ""
        private set
    var playing: Boolean = false
        private set

    fun read(context: Context) {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        title = prefs.getString(KEY_TITLE, "").orEmpty()
        artist = prefs.getString(KEY_ARTIST, "").orEmpty()
        playing = prefs.getBoolean(KEY_PLAYING, false)
    }

    fun write(context: Context, title: String, artist: String, playing: Boolean) {
        this.title = title
        this.artist = artist
        this.playing = playing
        context
            .getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .edit()
            .putString(KEY_TITLE, title)
            .putString(KEY_ARTIST, artist)
            .putBoolean(KEY_PLAYING, playing)
            .apply()
    }

    fun clear(context: Context) = write(context, "", "", false)
}

/**
 * Home-screen widget: the current track with transport controls.
 *
 * Everything is drawn from [AriaWidgetState] rather than from the media
 * session, because a widget update must never wait on a network fetch for
 * artwork. Buttons are dispatched as media key events, which is the one route
 * Android allows an app to reach its own session without holding
 * MEDIA_CONTENT_CONTROL.
 */
class AriaWidgetProvider : AppWidgetProvider() {

    override fun onUpdate(
        context: Context,
        manager: AppWidgetManager,
        ids: IntArray,
    ) {
        AriaWidgetState.read(context)
        for (id in ids) manager.updateAppWidget(id, buildViews(context))
    }

    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            ACTION_TOGGLE -> key(context, KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE)
            ACTION_NEXT -> key(context, KeyEvent.KEYCODE_MEDIA_NEXT)
            ACTION_PREVIOUS -> key(context, KeyEvent.KEYCODE_MEDIA_PREVIOUS)
            Intent.ACTION_BOOT_COMPLETED -> refresh(context)
            else -> {
                super.onReceive(context, intent)
                return
            }
        }
    }

    companion object {
        const val ACTION_TOGGLE = "com.aria.player.widget.TOGGLE"
        const val ACTION_NEXT = "com.aria.player.widget.NEXT"
        const val ACTION_PREVIOUS = "com.aria.player.widget.PREVIOUS"

        /** Redraws every placed widget, e.g. after Dart pushed a new track. */
        fun refresh(context: Context) {
            val manager = AppWidgetManager.getInstance(context) ?: return
            val ids = manager.getAppWidgetIds(
                ComponentName(context, AriaWidgetProvider::class.java),
            )
            if (ids.isEmpty()) return
            AriaWidgetState.read(context)
            for (id in ids) manager.updateAppWidget(id, buildViews(context))
        }

        private fun key(context: Context, keyCode: Int) {
            val audio = context.getSystemService(AudioManager::class.java) ?: return
            audio.dispatchMediaKeyEvent(KeyEvent(KeyEvent.ACTION_DOWN, keyCode))
            audio.dispatchMediaKeyEvent(KeyEvent(KeyEvent.ACTION_UP, keyCode))
        }

        private fun buildViews(context: Context): RemoteViews {
            val playing = AriaWidgetState.playing
            val title = AriaWidgetState.title
            val artist = AriaWidgetState.artist

            return RemoteViews(context.packageName, R.layout.aria_widget).apply {
                setTextViewText(
                    R.id.widget_title,
                    title.ifEmpty { "Not Playing" },
                )
                setTextViewText(
                    R.id.widget_artist,
                    if (title.isEmpty()) "Open Aria to start listening" else artist,
                )
                setImageViewResource(
                    R.id.widget_toggle,
                    if (playing) R.drawable.aria_widget_pause
                    else R.drawable.aria_widget_play,
                )
                setViewVisibility(
                    R.id.widget_controls,
                    if (title.isEmpty()) android.view.View.GONE
                    else android.view.View.VISIBLE,
                )
                setOnClickPendingIntent(R.id.widget_previous, command(context, ACTION_PREVIOUS, 1))
                setOnClickPendingIntent(R.id.widget_toggle, command(context, ACTION_TOGGLE, 2))
                setOnClickPendingIntent(R.id.widget_next, command(context, ACTION_NEXT, 3))
                setOnClickPendingIntent(R.id.widget_root, open(context))
            }
        }

        private fun command(context: Context, action: String, code: Int): PendingIntent =
            PendingIntent.getBroadcast(
                context,
                code,
                Intent(context, AriaWidgetProvider::class.java).setAction(action),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )

        private fun open(context: Context): PendingIntent {
            val launch = context.packageManager
                .getLaunchIntentForPackage(context.packageName)
                ?.apply {
                    action = Intent.ACTION_MAIN
                    addCategory(Intent.CATEGORY_LAUNCHER)
                    flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                        Intent.FLAG_ACTIVITY_RESET_TASK_IF_NEEDED
                }
                ?: Intent(Intent.ACTION_MAIN).setPackage(context.packageName)
            return PendingIntent.getActivity(
                context,
                0,
                launch,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
        }
    }
}
