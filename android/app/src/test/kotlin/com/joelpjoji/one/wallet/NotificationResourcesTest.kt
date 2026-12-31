package com.joelpjoji.one.wallet

import android.content.Context
import android.graphics.BitmapFactory
import androidx.test.core.app.ApplicationProvider
import org.junit.Assert.assertNotEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [28])
class NotificationResourcesTest {
    @Test fun pluginCanResolveNotificationIconsByName() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val resources = context.resources
        val icon = resources.getIdentifier("ic_notification", "drawable", context.packageName)
        assertNotEquals("Notification small icon must resolve by its plugin resource name", 0, icon)
        val largeIcon = resources.getIdentifier("ic_notification_large", "drawable", context.packageName)
        assertNotEquals("Notification large icon must resolve as a drawable", 0, largeIcon)
        val decodedLarge = requireNotNull(BitmapFactory.decodeResource(resources, largeIcon))
        assertNotEquals("Large icon width must be positive", 0, decodedLarge.width)
        val fallbackLarge = resources.getIdentifier("ic_launcher_foreground", "drawable", context.packageName)
        assertNotEquals("Fallback foreground drawable must remain available", 0, fallbackLarge)
        requireNotNull(BitmapFactory.decodeResource(resources, fallbackLarge))
        requireNotNull(resources.getDrawable(icon, context.theme))
    }
}
