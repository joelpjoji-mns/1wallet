package com.joelpjoji.one.wallet

import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.net.Uri
import androidx.test.core.app.ApplicationProvider
import java.io.File
import javax.xml.parsers.DocumentBuilderFactory
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.w3c.dom.Element

/** Checks the merged manifest, so a dependency upgrade that adds a permission or an export is caught too. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [28])
class ManifestContractTest {
    private lateinit var context: Context
    private lateinit var packageInfo: PackageInfo

    @Before
    fun setup() {
        context = ApplicationProvider.getApplicationContext()
        packageInfo = context.packageManager.getPackageInfo(
            context.packageName,
            PackageManager.GET_PERMISSIONS or PackageManager.GET_ACTIVITIES or PackageManager.GET_SERVICES or
                PackageManager.GET_RECEIVERS or PackageManager.GET_PROVIDERS or PackageManager.MATCH_DISABLED_COMPONENTS,
        )
    }

    private fun elements(file: String, tag: String): List<Element> {
        val nodes = DocumentBuilderFactory.newInstance().apply { isNamespaceAware = true }
            .newDocumentBuilder().parse(File(file)).getElementsByTagName(tag)
        return (0 until nodes.length).map { nodes.item(it) as Element }
    }

    @Test
    fun requestedPermissionsAreExactlyTheReviewedSet() {
        val app = setOf(
            "android.permission.INTERNET",
            "android.permission.CAMERA",
            "android.permission.READ_EXTERNAL_STORAGE",
            "android.permission.WRITE_EXTERNAL_STORAGE",
            "android.permission.READ_SMS",
            "android.permission.RECEIVE_SMS",
            "android.permission.POST_NOTIFICATIONS",
            "android.permission.USE_BIOMETRIC",
        )
        val libraries = setOf(
            "android.permission.VIBRATE",
            "android.permission.USE_FINGERPRINT",
            "android.permission.ACCESS_NETWORK_STATE",
            "android.permission.WAKE_LOCK",
            "android.permission.RECEIVE_BOOT_COMPLETED",
            "android.permission.FOREGROUND_SERVICE",
            "com.google.android.providers.gsf.permission.READ_GSERVICES",
            "${context.packageName}.DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION",
        )
        val requested = packageInfo.requestedPermissions!!.toSet()
        assertEquals(
            "New permissions need a privacy review and an updated Play data-safety form before they are listed " +
                "here. Unreviewed: ${requested - app - libraries}. No longer requested: ${app - requested}.",
            emptySet<String>(),
            (requested - app - libraries) + (app - requested),
        )
    }

    @Test
    fun legacyStoragePermissionsStopAtTheLastAndroidVersionThatNeedsThem() {
        val android = "http://schemas.android.com/apk/res/android"
        val limits = elements("src/main/AndroidManifest.xml", "uses-permission")
            .filter { it.hasAttributeNS(android, "maxSdkVersion") }
            .associate {
                it.getAttributeNS(android, "name").substringAfterLast('.') to it.getAttributeNS(android, "maxSdkVersion")
            }
        assertEquals(mapOf("READ_EXTERNAL_STORAGE" to "32", "WRITE_EXTERNAL_STORAGE" to "28"), limits)
    }

    @Test
    fun onlyReviewedComponentsAreReachableFromOtherApps() {
        val exported = buildMap<String, String?> {
            for (info in packageInfo.activities!!) if (info.exported) put(info.name, info.permission)
            for (info in packageInfo.receivers!!) if (info.exported) put(info.name, info.permission)
            for (info in packageInfo.services!!) if (info.exported) put(info.name, info.permission)
            for (info in packageInfo.providers.orEmpty()) if (info.exported) put(info.name, info.readPermission)
        }
        val pkg = context.packageName
        assertEquals(
            mapOf(
                "$pkg.SmsReceiver" to "android.permission.BROADCAST_SMS",
                "$pkg.NotificationReceiver" to "android.permission.BIND_NOTIFICATION_LISTENER_SERVICE",
                "$pkg.WalletWidgetConfigActivity" to null,
            ),
            // WidgetQaActivity lives in src/debug and never ships.
            exported.filterKeys { it.startsWith("$pkg.") && !it.startsWith("$pkg.MainActivityAlias_") } -
                "$pkg.WidgetQaActivity",
        )
        // Sign-in redirects have to be reachable; anything else from a library must sit behind a permission.
        assertEquals(
            setOf(
                "com.google.firebase.auth.internal.GenericIdpActivity",
                "com.google.firebase.auth.internal.RecaptchaActivity",
            ),
            exported.filter { (name, permission) -> !name.startsWith("$pkg.") && permission == null }.keys,
        )
    }

    @Test
    fun launcherAliasesAreTheOnlyWayInAndDeepLinksStayInternal() {
        val launchers = packageInfo.activities!!.filter { it.targetActivity != null }
        assertTrue(launchers.isNotEmpty())
        for (alias in launchers) {
            assertEquals(alias.name, MainActivity::class.java.name, alias.targetActivity)
            assertTrue(alias.name, alias.exported)
        }
        assertEquals(
            listOf("${context.packageName}.MainActivityAlias_107_fusion_flared_1w"),
            launchers.filter { it.enabled }.map { it.name },
        )
        for (uri in listOf("onewallet://app/add?type=expense", "onewallet://review", "https://app/add")) {
            val intent = Intent(Intent.ACTION_VIEW, Uri.parse(uri)).addCategory(Intent.CATEGORY_BROWSABLE)
                .setPackage(context.packageName)
            assertTrue(
                "$uri must not be launchable from a browser or another app",
                context.packageManager.queryIntentActivities(intent, PackageManager.MATCH_DISABLED_COMPONENTS).isEmpty(),
            )
        }
    }

    @Test
    fun everyWidgetSpecHasItsOwnRegisteredProviderAndInfo() {
        val receivers = context.packageManager.queryBroadcastReceivers(
            Intent(AppWidgetManager.ACTION_APPWIDGET_UPDATE).setPackage(context.packageName),
            PackageManager.GET_META_DATA,
        ).map { it.activityInfo }

        assertEquals(WalletWidgets.specs.keys, receivers.map { it.name.substringAfterLast('.') }.toSet())
        val infos = receivers.associate { it.name to it.metaData.getInt(AppWidgetManager.META_DATA_APPWIDGET_PROVIDER) }
        assertEquals("each widget needs its own picker entry", receivers.size, infos.values.toSet().size)
        for ((name, resource) in infos) assertEquals(name, "xml", context.resources.getResourceTypeName(resource))
    }

    @Test
    fun walletDataIsExcludedFromEveryBackupAndTransferPath() {
        fun excluded(section: Element): Set<Pair<String, String>> {
            assertEquals("an include would turn the section into an allow-list", 0, section.getElementsByTagName("include").length)
            val rules = section.getElementsByTagName("exclude")
            return (0 until rules.length).map { rules.item(it) as Element }
                .map { it.getAttribute("domain") to it.getAttribute("path") }.toSet()
        }
        val required = setOf(
            "sharedpref" to "FlutterSharedPreferences.xml",
            "sharedpref" to "HomeWidgetPreferences.xml",
            "sharedpref" to "wallet_widget_config.xml",
            "sharedpref" to "capture_notification_tracker.xml",
            "root" to "app_flutter/1wallet_ledger_state.json",
        ) + listOf("", "-journal", "-wal", "-shm").map { "database" to "capture_queue.db$it" }
        val extraction = "src/main/res/xml/widget_data_extraction_rules.xml"
        for ((name, section) in mapOf(
            "full backup" to elements("src/main/res/xml/widget_backup_rules.xml", "full-backup-content").single(),
            "cloud backup" to elements(extraction, "cloud-backup").single(),
            "device transfer" to elements(extraction, "device-transfer").single(),
        )) {
            assertEquals("$name leaks wallet data", emptySet<Pair<String, String>>(), required - excluded(section))
        }
    }
}
