package com.kapybara.kapynotes

import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.widget.RemoteViews

/**
 * Call Kapy on its own: one disc, one tap, a talk.
 *
 * A separate provider, so a Quick Action already on a Home Screen keeps the
 * action it was given. It has nothing to configure and nothing to remember:
 * the disc is always [QuickAction.CALL], drawn the same way the square widget
 * draws a chosen action.
 */
class CallKapyWidget : AppWidgetProvider() {
    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
    ) {
        for (id in appWidgetIds) {
            appWidgetManager.updateAppWidget(id, views(context))
        }
    }

    companion object {
        fun views(context: Context): RemoteViews =
            WriteNoteWidget.viewsFor(context, QuickAction.CALL)

        /** One of the two layouts [views] offers, for a render at a known size. */
        fun layout(context: Context, labelled: Boolean): RemoteViews =
            WriteNoteWidget.layoutFor(context, QuickAction.CALL, labelled)
    }
}
