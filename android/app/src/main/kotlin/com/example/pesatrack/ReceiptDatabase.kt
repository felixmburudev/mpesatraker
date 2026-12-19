package com.example.pesatrack

import android.content.ContentValues
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import org.json.JSONObject
import java.util.Calendar

/** Local receipt store. Settings remain in preferences. */
class ReceiptDatabase private constructor(context: Context) :
    SQLiteOpenHelper(context.applicationContext, "mpesa_tracker.db", null, 1) {
    private val legacy = context.applicationContext.getSharedPreferences("pesa_track_receipts", Context.MODE_PRIVATE)

    override fun onCreate(db: SQLiteDatabase) {
        db.execSQL("CREATE TABLE entries (key TEXT PRIMARY KEY, value TEXT NOT NULL, type INTEGER NOT NULL, day INTEGER, date INTEGER, kind TEXT, amount INTEGER, fee INTEGER, interest INTEGER)")
        db.execSQL("CREATE INDEX entries_date ON entries(date)")
        db.execSQL("CREATE INDEX entries_day ON entries(day)")
        db.execSQL("CREATE TABLE daily_summary (day INTEGER PRIMARY KEY, received INTEGER NOT NULL, spent INTEGER NOT NULL, fees INTEGER NOT NULL, interest INTEGER NOT NULL)")
        db.execSQL("CREATE TABLE metadata (key TEXT PRIMARY KEY)")
    }

    override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) {
        error("Missing receipt database migration")
    }

    private fun dayOf(date: Long): Long = Calendar.getInstance().apply {
        timeInMillis = date
        set(Calendar.HOUR_OF_DAY, 0)
        set(Calendar.MINUTE, 0)
        set(Calendar.SECOND, 0)
        set(Calendar.MILLISECOND, 0)
    }.timeInMillis

    private fun write(db: SQLiteDatabase, key: String, value: Any): Long? {
        val values = ContentValues().apply {
            put("key", key)
            put("value", value.toString())
            put("type", if (value is Boolean) 1 else 0)
        }
        var day: Long? = null
        if (value is String) {
            val json = runCatching { JSONObject(value) }.getOrNull()
            if (json != null && json.has("date")) {
                val date = json.getLong("date")
                day = dayOf(date)
                values.put("day", day)
                values.put("date", date)
                values.put("kind", json.optString("kind"))
                values.put("amount", json.optLong("amount"))
                values.put("fee", json.optLong("fee"))
                values.put("interest", json.optLong("accessFee"))
            }
        }
        db.insertWithOnConflict("entries", null, values, SQLiteDatabase.CONFLICT_REPLACE)
        return day
    }

    private fun rebuildDay(db: SQLiteDatabase, day: Long) {
        db.delete("daily_summary", "day = ?", arrayOf(day.toString()))
        db.rawQuery("""
            SELECT COALESCE(SUM(CASE WHEN e.kind='Received' THEN e.amount ELSE 0 END),0),
                   COALESCE(SUM(CASE WHEN e.kind='Payment' THEN e.amount+e.fee+e.interest
                     WHEN e.kind='Fuliza' THEN e.amount+e.interest ELSE 0 END),0),
                   COALESCE(SUM(CASE WHEN e.kind='Payment' THEN e.fee ELSE 0 END),0),
                   COALESCE(SUM(CASE WHEN e.kind IN ('Payment','Fuliza') THEN e.interest ELSE 0 END),0)
            FROM entries e WHERE e.day=? AND e.type=0
            AND NOT EXISTS (SELECT 1 FROM entries d WHERE d.key=e.key || ':deleted' AND d.type=1 AND d.value='true')
        """.trimIndent(), arrayOf(day.toString())).use { cursor ->
            if (cursor.moveToFirst()) db.insertOrThrow("daily_summary", null, ContentValues().apply {
                put("day", day)
                put("received", cursor.getLong(0))
                put("spent", cursor.getLong(1))
                put("fees", cursor.getLong(2))
                put("interest", cursor.getLong(3))
            })
        }
    }

    @Synchronized
    private fun database(): SQLiteDatabase {
        val db = writableDatabase
        val migrated = db.rawQuery("SELECT 1 FROM metadata WHERE key='legacy_import'", null)
            .use { it.moveToFirst() }
        if (!migrated) {
            db.beginTransaction()
            try {
                val days = mutableSetOf<Long>()
                for ((key, value) in legacy.all) {
                    if (value is String || value is Boolean) write(db, key, value)?.let(days::add)
                }
                days.forEach { rebuildDay(db, it) }
                db.execSQL("INSERT INTO metadata(key) VALUES ('legacy_import')")
                db.setTransactionSuccessful()
            } finally {
                db.endTransaction()
            }
        }
        return db
    }

    val all: Map<String, Any> get() {
        val result = mutableMapOf<String, Any>()
        database().rawQuery("SELECT key,value,type FROM entries", null).use { cursor ->
            while (cursor.moveToNext()) {
                result[cursor.getString(0)] = if (cursor.getInt(2) == 1)
                    cursor.getString(1) == "true" else cursor.getString(1)
            }
        }
        return result
    }

    private fun value(key: String): String? =
        database().rawQuery("SELECT value FROM entries WHERE key=?", arrayOf(key)).use {
            if (it.moveToFirst()) it.getString(0) else null
        }

    fun getString(key: String, fallback: String?): String? = value(key) ?: fallback
    fun getBoolean(key: String, fallback: Boolean): Boolean = value(key)?.toBooleanStrictOrNull() ?: fallback
    fun edit() = Editor()

    inner class Editor {
        private val changes = linkedMapOf<String, Any?>()
        fun putString(key: String, value: String) = apply { changes[key] = value }
        fun putBoolean(key: String, value: Boolean) = apply { changes[key] = value }
        fun remove(key: String) = apply { changes[key] = null }
        fun apply() {
            val db = database()
            db.beginTransaction()
            try {
                val days = mutableSetOf<Long>()
                for ((key, value) in changes) {
                    val receiptKey = key.removeSuffix(":deleted")
                    db.rawQuery("SELECT day FROM entries WHERE key=?", arrayOf(receiptKey)).use {
                        if (it.moveToFirst() && !it.isNull(0)) days.add(it.getLong(0))
                    }
                    if (value == null) db.delete("entries", "key=?", arrayOf(key))
                    else write(db, key, value)?.let(days::add)
                }
                days.forEach { rebuildDay(db, it) }
                db.setTransactionSuccessful()
            } finally {
                db.endTransaction()
            }
        }
    }

    fun dailySummaries(start: Long, end: Long): List<Map<String, Long>> {
        val result = mutableListOf<Map<String, Long>>()
        database().rawQuery("SELECT day,received,spent,fees,interest FROM daily_summary WHERE day BETWEEN ? AND ? ORDER BY day",
            arrayOf(dayOf(start).toString(), dayOf(end).toString())).use { cursor ->
            while (cursor.moveToNext()) result.add(mapOf(
                "day" to cursor.getLong(0), "received" to cursor.getLong(1),
                "spent" to cursor.getLong(2), "fees" to cursor.getLong(3), "interest" to cursor.getLong(4),
            ))
        }
        return result
    }

    companion object {
        @Volatile private var instance: ReceiptDatabase? = null
        fun get(context: Context): ReceiptDatabase = instance ?: synchronized(this) {
            instance ?: ReceiptDatabase(context).also { instance = it }
        }
    }
}
