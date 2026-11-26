package com.rohandas.hyprhand_mobile

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import android.view.View
import android.widget.RemoteViews
import android.widget.Toast
import androidx.core.widget.RemoteViewsCompat

/** Home screen grid of the rig's commands; a tap runs one. */
class CommandsWidget : AppWidgetProvider() {
    override fun onUpdate(c: Context, m: AppWidgetManager, ids: IntArray) {
        draw(c, m, ids)
        refresh(c)
    }

    companion object {
        fun refresh(c: Context) = c.sendBroadcast(
            Intent(c, CommandsWidgetActions::class.java).setAction(CommandsWidgetActions.REFRESH)
        )

        fun redraw(c: Context) {
            val m = AppWidgetManager.getInstance(c)
            draw(c, m, m.getAppWidgetIds(ComponentName(c, CommandsWidget::class.java)))
        }

        private fun draw(c: Context, m: AppWidgetManager, ids: IntArray) {
            if (ids.isEmpty()) return
            val session = WidgetStore.label(c)
            val commands = if (session == null) emptyList() else WidgetStore.commands(c)
            val status = WidgetStore.status(c)

            val open = PendingIntent.getActivity(
                c, 0,
                Intent(c, MainActivity::class.java)
                    .setAction("com.rohandas.hyprhand_mobile.OPEN")
                    .putExtra("page", "commands")
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            val reload = PendingIntent.getBroadcast(
                c, 1,
                Intent(c, CommandsWidgetActions::class.java).setAction(CommandsWidgetActions.REFRESH),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            // Mutable: each button fills in which command it is.
            val run = PendingIntent.getBroadcast(
                c, 2,
                Intent(c, CommandsWidgetActions::class.java).setAction(CommandsWidgetActions.RUN),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE,
            )

            for (id in ids) {
                val v = RemoteViews(c.packageName, R.layout.widget_commands)
                v.setTextViewText(R.id.title, session ?: "hyprhand")
                v.setOnClickPendingIntent(R.id.title, open)
                v.setOnClickPendingIntent(R.id.refresh, reload)
                v.setTextViewText(R.id.status, status ?: "")
                v.setViewVisibility(R.id.status, if (status != null && commands.isNotEmpty()) View.VISIBLE else View.GONE)
                v.setTextViewText(
                    R.id.empty,
                    when {
                        session == null -> "Log in to a rig in hyprhand"
                        status != null -> status
                        else -> "No commands on the rig"
                    },
                )
                v.setOnClickPendingIntent(R.id.empty, open)
                v.setEmptyView(R.id.grid, R.id.empty)
                v.setPendingIntentTemplate(R.id.grid, run)

                val items = RemoteViewsCompat.RemoteCollectionItems.Builder().setViewTypeCount(1)
                commands.forEachIndexed { i, cmd ->
                    val item = RemoteViews(c.packageName, R.layout.widget_command_item)
                    item.setTextViewText(R.id.item, cmd.label)
                    item.setOnClickFillInIntent(
                        R.id.item,
                        Intent()
                            .putExtra("id", cmd.id)
                            .putExtra("label", cmd.label)
                            .putExtra("cmd", cmd.cmd),
                    )
                    items.addItem(i.toLong(), item)
                }
                RemoteViewsCompat.setRemoteAdapter(c, v, id, R.id.grid, items.build())
                m.updateAppWidget(id, v)
            }
        }
    }
}

/** Not exported: only the widget's own buttons and the app can trigger these. */
class CommandsWidgetActions : BroadcastReceiver() {
    companion object {
        const val RUN = "com.rohandas.hyprhand_mobile.widget.RUN"
        const val REFRESH = "com.rohandas.hyprhand_mobile.widget.REFRESH"
    }

    private val ui = Handler(Looper.getMainLooper())

    override fun onReceive(c: Context, i: Intent) {
        val app = c.applicationContext
        val pending = goAsync()
        Thread {
            try {
                when (i.action) {
                    REFRESH -> fetch(app)
                    RUN -> run(
                        app,
                        WidgetStore.Command(i.getIntExtra("id", -1), i.getStringExtra("label") ?: "", i.getStringExtra("cmd") ?: ""),
                    )
                }
            } finally {
                pending.finish()
            }
        }.start()
    }

    private fun fetch(c: Context) {
        val s = WidgetStore.session(c) ?: return CommandsWidget.redraw(c)
        try {
            WidgetStore.setCommands(c, WidgetRig(s).commands())
        } catch (e: Exception) {
            fail(c, s, e)
        }
        CommandsWidget.redraw(c)
    }

    private fun run(c: Context, cmd: WidgetStore.Command) {
        val s = WidgetStore.session(c) ?: return toast(c, "Log in to a rig in hyprhand")
        try {
            val rig = WidgetRig(s)
            // Ids are list positions: make sure ours still means the same command.
            val now = rig.commands()
            WidgetStore.setCommands(c, now)
            CommandsWidget.redraw(c)
            if (cmd !in WidgetStore.parse(now)) return toast(c, "Commands changed on the rig — tap again")
            toast(c, "${cmd.label}: ${rig.run(cmd.id)}")
        } catch (e: Exception) {
            toast(c, "${cmd.label}: ${fail(c, s, e)}")
            CommandsWidget.redraw(c)
        }
    }

    /** Records the failure on the widget and returns a message for it. */
    private fun fail(c: Context, s: WidgetStore.Session, e: Exception): String {
        if (e is RigError && e.code == 401) {
            WidgetStore.forget(c, s.url)
            return "Session expired — log in again in hyprhand"
        }
        val msg = if (e is RigError) e.message ?: "Error" else "Can't reach ${s.label}"
        WidgetStore.setStatus(c, msg)
        return msg
    }

    private fun toast(c: Context, s: String) {
        ui.post { Toast.makeText(c, s, Toast.LENGTH_SHORT).show() }
    }
}
