package dev.chomusuke.media_session

import kotlin.test.Test
import kotlin.test.assertNotNull

internal class MediaSessionPluginTest {
    @Test
    fun pluginInstantiatesCleanly() {
        val plugin = MediaSessionPlugin()
        assertNotNull(plugin)
    }
}
