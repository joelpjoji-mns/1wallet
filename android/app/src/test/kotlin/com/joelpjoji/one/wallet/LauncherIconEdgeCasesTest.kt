package com.joelpjoji.one.wallet

import android.content.ComponentName
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Looper
import java.util.concurrent.ExecutorService
import java.util.concurrent.TimeUnit
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.LooperMode
import org.robolectric.util.ReflectionHelpers

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [28])
@LooperMode(LooperMode.Mode.PAUSED)
class LauncherIconEdgeCasesTest {
    private lateinit var activity: MainActivity
    private lateinit var worker: ExecutorService
    private val default = "107_fusion_flared_1w"
    private val alternate = "01_1w_navy_emerald"

    @Before
    fun setup() {
        activity = Robolectric.buildActivity(MainActivity::class.java).get()
        worker = ReflectionHelpers.getField(activity, "ioExecutor")
    }

    @After
    fun tearDown() {
        worker.shutdownNow()
    }

    private fun drain() {
        worker.submit {}.get(5, TimeUnit.SECONDS)
        shadowOf(Looper.getMainLooper()).idle()
    }

    private fun launchers() = activity.packageManager.queryIntentActivities(
        Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER).setPackage(activity.packageName), 0,
    ).map { it.activityInfo.name.substringAfterLast("MainActivityAlias_") }

    private fun switchTo(id: String, restart: Boolean = false): List<Boolean> {
        val replies = mutableListOf<Boolean>()
        activity.switchAppIcon(id, restart) { replies.add(it) }
        drain()
        return replies
    }

    private fun currentIcon(): String {
        val replies = mutableListOf<String>()
        activity.readAppIconId { replies.add(it) }
        drain()
        return replies.single()
    }

    private fun setAlias(id: String, state: Int) = activity.packageManager.setComponentEnabledSetting(
        ComponentName(activity, "${activity.packageName}.MainActivityAlias_$id"), state, PackageManager.DONT_KILL_APP,
    )

    @Test
    fun anAppWithNoEnabledLauncherIsRepairedByAnyChoice() {
        for (choice in listOf(default, alternate)) {
            setAlias(default, PackageManager.COMPONENT_ENABLED_STATE_DISABLED)
            setAlias(alternate, PackageManager.COMPONENT_ENABLED_STATE_DISABLED)
            assertTrue(launchers().isEmpty())
            assertEquals("the picker still needs a selection to show", default, currentIcon())

            assertEquals(listOf(true), switchTo(choice))
            assertEquals(listOf(choice), launchers())
            assertEquals(choice, currentIcon())
        }
    }

    @Test
    fun choosingTheCurrentIconAgainNeitherChangesNorRestartsTheApp() {
        assertEquals(listOf(true), switchTo(default, restart = true))
        assertEquals(listOf(default), launchers())
        assertTrue("no needless restart", shadowOf(activity).nextStartedActivity == null && !activity.isFinishing)

        switchTo(alternate)
        assertEquals(listOf(true), switchTo(alternate, restart = true))
        assertEquals(listOf(alternate), launchers())
        assertTrue("no needless restart", shadowOf(activity).nextStartedActivity == null && !activity.isFinishing)
    }

    @Test
    fun aChangedIconRestartsThroughTheNewLauncher() {
        assertEquals(listOf(true), switchTo(alternate, restart = true))
        assertEquals(
            "${activity.packageName}.MainActivityAlias_$alternate",
            shadowOf(activity).nextStartedActivity.component!!.className,
        )
        assertTrue(activity.isFinishing)
    }

    @Test
    fun everySupportedIconLeavesExactlyOneLauncherAndNeverDisablesMainActivity() {
        val pm = activity.packageManager
        val main = ComponentName(activity, MainActivity::class.java)
        val before = pm.getComponentEnabledSetting(main)
        val ids = ReflectionHelpers.getField<Iterable<String>>(activity, "APP_ICON_IDS").toList()
        val aliases = pm.getPackageInfo(
            activity.packageName, PackageManager.GET_ACTIVITIES or PackageManager.MATCH_DISABLED_COMPONENTS,
        ).activities!!.filter { it.targetActivity != null }.map { it.name.substringAfterLast("MainActivityAlias_") }
        assertEquals("native list and manifest aliases must match", aliases.toSet(), ids.toSet())

        for (id in ids.filter { it != default } + default) {
            assertEquals(id, listOf(true), switchTo(id))
            assertEquals(listOf(id), launchers())
            assertEquals(before, pm.getComponentEnabledSetting(main))
        }
    }
}
