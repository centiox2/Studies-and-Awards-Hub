package com.clienttracker.client_tracker

import android.app.Activity
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageInstaller
import android.net.ConnectivityManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import androidx.core.app.NotificationCompat
import androidx.core.content.FileProvider
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.lang.ref.WeakReference
import kotlin.concurrent.thread

/** Lends files from the updates folder (res/xml/update_files.xml). */
class UpdateFiles : FileProvider()

/**
 * New versions of the app: the app downloads and checks one, and Android
 * installs it. It takes only an APK signed with the same key, and keeps the
 * app's data.
 *
 * From Android 12 an app may update itself without the person being asked,
 * once they've let it install apps. The update then goes in when they choose
 * Update now, or by itself after they've been away from the app for a while
 * ([UpdateJob]). Earlier, or where the phone's maker asks anyway, Android's
 * installer opens and the person agrees there.
 */
object UpdateInstall {
    private const val PREFS = "sahub_update"
    private const val ASKED_BY = "asked_by_version"
    private const val AWAY_FILE = "away_file"

    /** Far from WorkManager's own, which count up from 0. */
    private const val JOB = 1_900_000_001
    private const val CHANNEL = "sahub_updates"
    private const val NOTIFICATION = 1_900_000_002

    /** Away this long, someone isn't just looking something up elsewhere. */
    private const val AWAY_MS = 30 * 60 * 1000L

    private val main = Handler(Looper.getMainLooper())

    /** The app can be seen. */
    @Volatile
    var seen = false
        private set

    private var activity: WeakReference<Activity>? = null

    /** "Update now" in the app, until Android has answered. */
    private var waiting: MethodChannel.Result? = null
    private var waitingFile: File? = null

    fun register(activity: Activity, messenger: BinaryMessenger) {
        this.activity = WeakReference(activity)
        val context = activity.applicationContext
        MethodChannel(messenger, "sahub/update").setMethodCallHandler { call, result ->
            when (call.method) {
                // Released for 64-bit phones only.
                "supported" -> result.success(Build.SUPPORTED_64_BIT_ABIS.isNotEmpty())
                "costly" -> result.success(costly(context))
                "quiet" -> result.success(quiet(context))
                "fetch", "fetched", "takeFetched", "dropFetched" ->
                    fetching(context, call, result)
                "install" -> try {
                    val file = ours(context, call.arguments as String)
                    if (quiet(context)) installNow(context, file, result)
                    else {
                        open(activity, file)
                        result.success(null)
                    }
                } catch (e: Exception) {
                    result.error("not_started", e.javaClass.simpleName, null)
                }
                "whenAway" -> try {
                    whenAway(context, ours(context, call.arguments as String))
                    result.success(null)
                } catch (e: Exception) {
                    result.error("not_started", e.javaClass.simpleName, null)
                }
                else -> result.notImplemented()
            }
        }
    }

    /** The download (UpdateFetch.kt), off the main thread: it's another
     *  app's, and a copy of 30 MB. */
    private fun fetching(context: Context, call: MethodCall, result: MethodChannel.Result) {
        thread {
            val answer = try {
                val value: Any? = when (call.method) {
                    "fetch" -> UpdateFetch.start(
                        context,
                        call.argument<String>("url")!!,
                        call.argument<String>("sha256")!!,
                        metered = costly(context),
                    )
                    "fetched" -> UpdateFetch.state(context).toList()
                    "takeFetched" -> {
                        val to = File(call.arguments as String).canonicalFile
                        require(to.parentFile == File(context.filesDir, "updates").canonicalFile)
                        UpdateFetch.take(context, to)
                        null
                    }
                    else -> {
                        UpdateFetch.drop(context)
                        null
                    }
                }
                Result.success(value)
            } catch (e: Exception) {
                Result.failure(e)
            }
            main.post {
                answer.fold(
                    { result.success(it) },
                    { result.error("not_fetched", it.javaClass.simpleName, null) },
                )
            }
        }
    }

    /** The app comes into sight: nothing is installed under someone's hands. */
    fun shown(context: Context) {
        seen = true
        scheduler(context).cancel(JOB)
        notifications(context).cancel(NOTIFICATION)
    }

    fun hidden() {
        seen = false
    }

    /** Mobile data, or Wi-Fi that counts as it (a shared phone). */
    private fun costly(context: Context): Boolean =
        (context.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager)
            .isActiveNetworkMetered

    /** Android would install an update without asking. */
    private fun quiet(context: Context): Boolean =
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
            context.packageManager.canRequestPackageInstalls() &&
            // It asked anyway, or refused: not tried again by this version.
            prefs(context).getLong(ASKED_BY, -1) != installed(context)

    private fun ours(context: Context, path: String): File {
        val file = File(path).canonicalFile
        val folder = File(context.filesDir, "updates").canonicalFile
        require(file.parentFile == folder && file.extension == "apk" && file.isFile)
        return file
    }

    /** Android's own installer, which asks. */
    private fun open(context: Context, file: File) {
        val uri = FileProvider.getUriForFile(
            context, "${context.packageName}.updates", file,
        )
        context.startActivity(
            Intent(Intent.ACTION_VIEW)
                .setDataAndType(uri, "application/vnd.android.package-archive")
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                // Of its own: it goes on when this app is closed for it.
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
        )
    }

    /** Chosen in the app. Android closes it, so [result] is only answered
     *  if the person has to agree after all, or it can't be done. */
    private fun installNow(context: Context, file: File, result: MethodChannel.Result) {
        if (waiting != null) return result.error("not_started", "busy", null)
        waiting = result
        waitingFile = file
        thread {
            try {
                commit(context, file, now = true)
            } catch (e: Exception) {
                main.post { askInstead(context) }
            }
        }
    }

    /** Once the app has been out of sight for a while. */
    private fun whenAway(context: Context, file: File) {
        // Back already, or the person has to be asked.
        if (seen || !quiet(context)) return
        prefs(context).edit().putString(AWAY_FILE, file.path).apply()
        scheduler(context).schedule(
            JobInfo.Builder(JOB, ComponentName(context, UpdateJob::class.java))
                .setMinimumLatency(AWAY_MS)
                .setRequiresBatteryNotLow(true)
                .setPersisted(true)
                .build(),
        )
    }

    /** [UpdateJob], on a thread of its own. */
    fun installAway(context: Context) {
        val path = prefs(context).getString(AWAY_FILE, null) ?: return
        prefs(context).edit().remove(AWAY_FILE).apply()
        if (seen || !quiet(context)) return
        val file = ours(context, path)
        // Installed some other way meanwhile.
        val there = context.packageManager.getPackageArchiveInfo(file.path, 0) ?: return
        if (code(there) <= installed(context)) return
        commit(context, file, now = false)
    }

    /** Hands the APK to Android, which answers [UpdateDone]. */
    private fun commit(context: Context, file: File, now: Boolean) {
        val installer = context.packageManager.packageInstaller
        for (left in installer.mySessions) {
            try {
                installer.abandonSession(left.sessionId)
            } catch (_: Exception) {
                // Finished meanwhile.
            }
        }
        val params = PackageInstaller.SessionParams(
            PackageInstaller.SessionParams.MODE_FULL_INSTALL,
        ).apply {
            setAppPackageName(context.packageName)
            setSize(file.length())
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                setRequireUserAction(
                    PackageInstaller.SessionParams.USER_ACTION_NOT_REQUIRED,
                )
            }
        }
        val id = installer.createSession(params)
        try {
            installer.openSession(id).use { session ->
                session.openWrite("SAHub.apk", 0, file.length()).use { out ->
                    file.inputStream().use { it.copyTo(out, 256 * 1024) }
                    session.fsync(out)
                }
                // Opened while it was being copied: another time.
                if (!now && seen) {
                    session.abandon()
                    return
                }
                // Android adds its answer, so the intent can be changed; it
                // names this app's own receiver, which nothing else can call.
                val answer = PendingIntent.getBroadcast(
                    context, id,
                    Intent(context, UpdateDone::class.java).putExtra(UpdateDone.NOW, now),
                    PendingIntent.FLAG_UPDATE_CURRENT or
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                            PendingIntent.FLAG_MUTABLE
                        } else {
                            0
                        },
                )
                session.commit(answer.intentSender)
            }
        } catch (e: Exception) {
            try {
                installer.abandonSession(id)
            } catch (_: Exception) {
                // Gone already.
            }
            throw e
        }
    }

    /** Android wants the person to agree: shown if they chose it just now. */
    fun asked(context: Context, id: Int, confirm: Intent?) {
        noQuiet(context)
        val from = activity?.get()
        if (confirm == null || waiting == null || from == null || !seen) {
            try {
                context.packageManager.packageInstaller.abandonSession(id)
            } catch (_: Exception) {
                // Gone already.
            }
            return askInstead(context)
        }
        try {
            from.startActivity(confirm)
            answer(null)
        } catch (_: Exception) {
            askInstead(context)
        }
    }

    /** It couldn't be done without asking. */
    fun failed(context: Context) {
        noQuiet(context)
        askInstead(context)
    }

    /** Android's own installer for what the person chose; nothing if it was
     *  going in by itself (it's offered in the app). */
    private fun askInstead(context: Context) {
        val file = waitingFile
        if (waiting == null || file == null) return
        try {
            open(activity?.get() ?: context, file)
            answer(null)
        } catch (e: Exception) {
            answer(e)
        }
    }

    private fun answer(problem: Exception?) {
        val result = waiting
        waiting = null
        waitingFile = null
        if (problem == null) result?.success(null)
        else result?.error("not_started", problem.javaClass.simpleName, null)
    }

    /** The new version, just installed by Update now: opened again. Android
     *  may not let it, as nobody has touched it yet; then a notification
     *  does. */
    fun reopen(context: Context, done: () -> Unit) {
        val intent = context.packageManager.getLaunchIntentForPackage(context.packageName)
        if (intent == null) return done()
        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        try {
            context.startActivity(intent)
        } catch (_: Exception) {
            // The notification, then.
        }
        main.postDelayed({
            try {
                if (!seen) sayUpdated(context, intent)
            } finally {
                done()
            }
        }, 3000)
    }

    private fun sayUpdated(context: Context, open: Intent) {
        val manager = notifications(context)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            manager.createNotificationChannel(
                NotificationChannel(
                    CHANNEL, "App updates", NotificationManager.IMPORTANCE_DEFAULT,
                ).apply {
                    description = "Says when S&A Hub has been updated."
                    setSound(null, null)
                },
            )
        }
        manager.notify(
            NOTIFICATION,
            NotificationCompat.Builder(context, CHANNEL)
                .setSmallIcon(R.drawable.ic_stat_notify)
                .setContentTitle("S&A Hub is updated")
                .setContentText("Tap to open it again.")
                .setContentIntent(
                    PendingIntent.getActivity(
                        context, 0, open,
                        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                    ),
                )
                .setAutoCancel(true)
                .build(),
        )
    }

    private fun noQuiet(context: Context) =
        prefs(context).edit().putLong(ASKED_BY, installed(context)).apply()

    private fun prefs(context: Context) =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    private fun scheduler(context: Context) =
        context.getSystemService(Context.JOB_SCHEDULER_SERVICE) as JobScheduler

    private fun notifications(context: Context) =
        context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

    private fun installed(context: Context): Long =
        code(context.packageManager.getPackageInfo(context.packageName, 0))

    @Suppress("DEPRECATION")
    private fun code(info: PackageInfo): Long =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            info.longVersionCode
        } else {
            info.versionCode.toLong()
        }
}

/** What Android says about an update. After one that went in, this runs in
 *  the new version. */
class UpdateDone : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val app = context.applicationContext
        when (intent.getIntExtra(PackageInstaller.EXTRA_STATUS, NO_STATUS)) {
            NO_STATUS -> {}
            PackageInstaller.STATUS_SUCCESS ->
                if (intent.getBooleanExtra(NOW, false)) {
                    val going = goAsync()
                    UpdateInstall.reopen(app) { going.finish() }
                }
            PackageInstaller.STATUS_PENDING_USER_ACTION -> UpdateInstall.asked(
                app,
                intent.getIntExtra(PackageInstaller.EXTRA_SESSION_ID, -1),
                confirmation(intent),
            )
            else -> UpdateInstall.failed(app)
        }
    }

    @Suppress("DEPRECATION")
    private fun confirmation(intent: Intent): Intent? =
        if (Build.VERSION.SDK_INT >= 33) {
            intent.getParcelableExtra(Intent.EXTRA_INTENT, Intent::class.java)
        } else {
            intent.getParcelableExtra(Intent.EXTRA_INTENT)
        }

    companion object {
        /** Chosen with Update now, so the app opens again. */
        const val NOW = "now"
        private const val NO_STATUS = Int.MIN_VALUE
    }
}

/** Installs the update that's ready, with the app out of sight. */
class UpdateJob : JobService() {
    override fun onStartJob(params: JobParameters): Boolean {
        val app = applicationContext
        thread {
            try {
                UpdateInstall.installAway(app)
            } catch (_: Exception) {
                // It stays offered in the app, and is tried again from there.
            }
            jobFinished(params, false)
        }
        return true
    }

    override fun onStopJob(params: JobParameters): Boolean = false
}
