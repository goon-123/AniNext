package com.aninext.tv

import android.app.Activity
import android.app.Dialog
import android.os.Bundle
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import android.widget.BaseAdapter
import android.widget.ListView
import android.widget.TextView
import com.aninext.tv.link.Chapter

/** The parts of a video, on the right of the screen: name, and from when to when. */
class ChapterList(
    private val activity: Activity,
    private val chapters: List<Chapter>,
    private val duration: Double?,
    position: Double,
    private val picked: (Chapter) -> Unit,
) : Dialog(activity, R.style.Theme_AniNextTV_List) {
    private val current = chapters.indexOfLast { it.start <= position + 0.5 }.coerceAtLeast(0)

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        setContentView(R.layout.chapters)
        window?.apply {
            setLayout((420 * context.resources.displayMetrics.density).toInt(), WindowManager.LayoutParams.MATCH_PARENT)
            setGravity(Gravity.END)
            clearFlags(WindowManager.LayoutParams.FLAG_DIM_BEHIND)
            addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        }
        setCanceledOnTouchOutside(true)
        findViewById<ListView>(R.id.list).apply {
            adapter = Rows()
            setSelection(current)
            setOnItemClickListener { _, _, index, _ ->
                picked(chapters[index])
                dismiss()
            }
            requestFocus()
        }
    }

    private inner class Rows : BaseAdapter() {
        override fun getCount() = chapters.size
        override fun getItem(index: Int) = chapters[index]
        override fun getItemId(index: Int) = index.toLong()
        override fun getView(index: Int, old: View?, parent: ViewGroup): View {
            val row = old ?: activity.layoutInflater.inflate(R.layout.chapter, parent, false)
            row.findViewById<TextView>(R.id.chapter_name).text = chapters[index].title ?: activity.getString(R.string.chapter, index + 1)
            val end = chapters.getOrNull(index + 1)?.start ?: duration
            row.findViewById<TextView>(R.id.chapter_time).text = time(chapters[index].start) + (end?.let { " – " + time(it) } ?: "")
            row.isActivated = index == current
            row.findViewById<View>(R.id.chapter_now).visibility = if (index == current) View.VISIBLE else View.INVISIBLE
            return row
        }
    }

    private fun time(seconds: Double): String {
        val all = seconds.toLong()
        val rest = "%02d:%02d".format(all / 60 % 60, all % 60)
        return if ((duration ?: 0.0) >= 3600 || all >= 3600) "${all / 3600}:$rest" else rest
    }
}
