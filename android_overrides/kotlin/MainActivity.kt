package com.liontemarian.organizator

import android.Manifest
import android.app.Activity
import android.content.ContentUris
import android.content.ContentValues
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.provider.CalendarContract
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.util.TimeZone
import java.util.zip.ZipEntry
import java.util.zip.ZipInputStream
import java.util.zip.ZipOutputStream

class MainActivity : FlutterActivity() {
    private val channelName = "organizator/native"
    private val reqPerm = 4101
    private val reqExport = 4102
    private val reqImport = 4103

    private var pendingPerm: MethodChannel.Result? = null
    private var pendingDoc: MethodChannel.Result? = null
    private var pendingArgs: Map<*, *>? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "updateWidget" -> {
                            AgendaWidget.refreshAll(this)
                            result.success(true)
                        }
                        "calPermission" -> requestCalPermission(result)
                        "calList" -> result.success(listCalendars())
                        "calUpsert" -> result.success(upsertEvent(call.arguments as Map<*, *>))
                        "calDelete" -> {
                            val id = (call.argument<Any>("eventId") as Number).toLong()
                            deleteEvent(id)
                            result.success(true)
                        }
                        "backupExport" -> startDocument(reqExport, call.arguments as Map<*, *>, result)
                        "backupImport" -> startDocument(reqImport, call.arguments as Map<*, *>, result)
                        else -> result.notImplemented()
                    }
                } catch (e: Exception) {
                    result.error("ERR", e.message, null)
                }
            }
    }

    // ---------------- Calendar ----------------

    private fun hasCalPermission(): Boolean =
        checkSelfPermission(Manifest.permission.READ_CALENDAR) == PackageManager.PERMISSION_GRANTED &&
            checkSelfPermission(Manifest.permission.WRITE_CALENDAR) == PackageManager.PERMISSION_GRANTED

    private fun requestCalPermission(result: MethodChannel.Result) {
        if (hasCalPermission()) {
            result.success(true)
            return
        }
        pendingPerm = result
        requestPermissions(
            arrayOf(Manifest.permission.READ_CALENDAR, Manifest.permission.WRITE_CALENDAR),
            reqPerm
        )
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == reqPerm) {
            val ok = grantResults.isNotEmpty() &&
                grantResults.all { it == PackageManager.PERMISSION_GRANTED }
            pendingPerm?.success(ok)
            pendingPerm = null
        }
    }

    private fun listCalendars(): List<Map<String, Any>> {
        val list = ArrayList<Map<String, Any>>()
        if (!hasCalPermission()) return list
        val projection = arrayOf(
            CalendarContract.Calendars._ID,
            CalendarContract.Calendars.CALENDAR_DISPLAY_NAME,
            CalendarContract.Calendars.ACCOUNT_NAME,
            CalendarContract.Calendars.CALENDAR_ACCESS_LEVEL
        )
        contentResolver.query(CalendarContract.Calendars.CONTENT_URI, projection, null, null, null)
            ?.use { c ->
                while (c.moveToNext()) {
                    if (c.getInt(3) < CalendarContract.Calendars.CAL_ACCESS_CONTRIBUTOR) continue
                    list.add(
                        mapOf(
                            "id" to c.getLong(0),
                            "name" to (c.getString(1) ?: ""),
                            "account" to (c.getString(2) ?: "")
                        )
                    )
                }
            }
        return list
    }

    private fun upsertEvent(a: Map<*, *>): Long {
        if (!hasCalPermission()) throw Exception("Fără permisiune la calendar")
        val v = ContentValues()
        v.put(CalendarContract.Events.CALENDAR_ID, (a["calId"] as Number).toLong())
        v.put(CalendarContract.Events.TITLE, a["title"] as String?)
        v.put(CalendarContract.Events.DESCRIPTION, (a["description"] as String?) ?: "")
        v.put(CalendarContract.Events.DTSTART, (a["start"] as Number).toLong())
        v.put(CalendarContract.Events.EVENT_TIMEZONE, TimeZone.getDefault().id)
        val rrule = a["rrule"] as String?
        if (rrule != null) {
            v.put(CalendarContract.Events.RRULE, rrule)
            v.put(CalendarContract.Events.DURATION, a["duration"] as String?)
            v.putNull(CalendarContract.Events.DTEND)
            val ex = a["exdate"] as String?
            if (ex != null) v.put(CalendarContract.Events.EXDATE, ex)
            else v.putNull(CalendarContract.Events.EXDATE)
        } else {
            v.put(CalendarContract.Events.DTEND, (a["end"] as Number).toLong())
            v.putNull(CalendarContract.Events.RRULE)
            v.putNull(CalendarContract.Events.DURATION)
        }
        val existing = (a["eventId"] as Number?)?.toLong()
        if (existing != null) {
            val uri = ContentUris.withAppendedId(CalendarContract.Events.CONTENT_URI, existing)
            v.remove(CalendarContract.Events.CALENDAR_ID)
            val n = contentResolver.update(uri, v, null, null)
            if (n > 0) return existing
            v.put(CalendarContract.Events.CALENDAR_ID, (a["calId"] as Number).toLong())
        }
        val uri = contentResolver.insert(CalendarContract.Events.CONTENT_URI, v)
            ?: throw Exception("Nu am putut adăuga evenimentul în calendar")
        return uri.lastPathSegment!!.toLong()
    }

    private fun deleteEvent(id: Long) {
        if (!hasCalPermission()) return
        contentResolver.delete(
            ContentUris.withAppendedId(CalendarContract.Events.CONTENT_URI, id), null, null
        )
    }

    // ---------------- Backup ----------------

    @Suppress("DEPRECATION")
    private fun startDocument(req: Int, args: Map<*, *>, result: MethodChannel.Result) {
        pendingDoc = result
        pendingArgs = args
        val intent = if (req == reqExport) {
            Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = "application/zip"
                putExtra(Intent.EXTRA_TITLE, args["name"] as String?)
            }
        } else {
            Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = "*/*"
            }
        }
        startActivityForResult(intent, req)
    }

    @Deprecated("Deprecated in Java")
    @Suppress("DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != reqExport && requestCode != reqImport) return
        val res = pendingDoc
        val args = pendingArgs
        pendingDoc = null
        pendingArgs = null
        if (res == null || args == null) return
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            res.success(false)
            return
        }
        Thread {
            try {
                if (requestCode == reqExport) writeZip(uri, args) else readZip(uri, args)
                runOnUiThread { res.success(true) }
            } catch (e: Exception) {
                runOnUiThread { res.error("BACKUP", e.message, null) }
            }
        }.start()
    }

    private fun writeZip(uri: Uri, a: Map<*, *>) {
        val db = File(a["db"] as String)
        val photos = File(a["photos"] as String)
        val os = contentResolver.openOutputStream(uri) ?: throw Exception("Nu pot scrie fișierul")
        os.use { out ->
            ZipOutputStream(out).use { zip ->
                if (db.exists()) {
                    zip.putNextEntry(ZipEntry("organizator.db"))
                    FileInputStream(db).use { it.copyTo(zip) }
                    zip.closeEntry()
                }
                photos.listFiles()?.filter { it.isFile }?.forEach { f ->
                    zip.putNextEntry(ZipEntry("poze/" + f.name))
                    FileInputStream(f).use { it.copyTo(zip) }
                    zip.closeEntry()
                }
            }
        }
    }

    private fun readZip(uri: Uri, a: Map<*, *>) {
        val db = File(a["db"] as String)
        val photos = File(a["photos"] as String)
        photos.mkdirs()
        val tmp = File(db.path + ".restore")
        var foundDb = false
        val ins = contentResolver.openInputStream(uri) ?: throw Exception("Nu pot citi fișierul")
        ins.use { input ->
            ZipInputStream(input).use { zip ->
                var e = zip.nextEntry
                while (e != null) {
                    if (!e.isDirectory) {
                        val name = e.name
                        val target = when {
                            name == "organizator.db" -> {
                                foundDb = true
                                tmp
                            }
                            name.startsWith("poze/") -> File(photos, File(name).name)
                            else -> null
                        }
                        if (target != null) FileOutputStream(target).use { zip.copyTo(it) }
                    }
                    zip.closeEntry()
                    e = zip.nextEntry
                }
            }
        }
        if (!foundDb) throw Exception("Fișierul ales nu e un backup Organizator")
        for (suffix in listOf("-wal", "-shm", "-journal")) File(db.path + suffix).delete()
        db.delete()
        if (!tmp.renameTo(db)) {
            tmp.copyTo(db, overwrite = true)
            tmp.delete()
        }
    }
}
