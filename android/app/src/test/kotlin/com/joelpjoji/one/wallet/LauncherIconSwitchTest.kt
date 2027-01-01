package com.joelpjoji.one.wallet

import android.content.ComponentName
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Looper
import java.util.concurrent.ExecutorService
import java.util.concurrent.TimeUnit
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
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
class LauncherIconSwitchTest {
    private lateinit var activity: MainActivity
    private lateinit var worker: ExecutorService

    @Before
    fun setup() {
        activity = Robolectric.buildActivity(MainActivity::class.java).get()
        worker = ReflectionHelpers.getField(activity, "ioExecutor")
    }

    @After
    fun tearDown() {
        worker.shutdownNow()
    }

    private fun activeLaunchers(): Set<String> = activity.packageManager.queryIntentActivities(
        Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER).setPackage(activity.packageName),
        0,
    ).map { it.activityInfo.name.substringAfterLast('.') }.toSet()

    private fun switchTo(id: String): List<Boolean> {
        val replies = mutableListOf<Boolean>()
        activity.switchAppIcon(id, restart = false) { replies.add(it) }
        // The barrier only schedules the reply; assertions observe PackageManager.
        worker.submit {}.get(5, TimeUnit.SECONDS)
        shadowOf(Looper.getMainLooper()).idle()
        return replies
    }

    @Test
    fun switchingRepairsMultipleEnabledAliasesWithoutDisablingMainActivity() {
        val default = "MainActivityAlias_107_fusion_flared_1w"
        val alternate = "MainActivityAlias_01_1w_navy_emerald"
        val target = "MainActivityAlias_04_1w_gradient_aurora"
        val pm = activity.packageManager
        val main = ComponentName(activity, MainActivity::class.java)
        val originalMainState = pm.getComponentEnabledSetting(main)
        assertEquals(setOf(default), activeLaunchers())
        pm.setComponentEnabledSetting(
            ComponentName(activity, "${activity.packageName}.$alternate"),
            PackageManager.COMPONENT_ENABLED_STATE_ENABLED,
            PackageManager.DONT_KILL_APP,
        )
        assertEquals(setOf(default, alternate), activeLaunchers())

        assertEquals(listOf(true), switchTo("04_1w_gradient_aurora"))
        assertEquals(setOf(target), activeLaunchers())
        assertEquals(originalMainState, pm.getComponentEnabledSetting(main))
        assertFalse("restart=false must not finish the activity", activity.isFinishing)

        assertEquals(listOf(true), switchTo("107_fusion_flared_1w"))
        assertEquals(setOf(default), activeLaunchers())
    }

    @Test
    fun unknownIconIsRejectedWithoutChangingTheLauncher() {
        val current = activeLaunchers()
        assertEquals(1, current.size)
        assertEquals(listOf(false), switchTo("not-a-launcher-icon"))
        assertEquals(current, activeLaunchers())
        assertFalse(activity.isFinishing)
    }
}
