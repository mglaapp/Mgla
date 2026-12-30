package com.follow.clash.plugins

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotSame
import org.junit.Assert.assertTrue
import org.junit.Test

class LauncherShortcutTest {
    @Test
    fun publishesOffCallerThread() = runBlocking {
        val caller = Thread.currentThread()
        assertTrue(updateLauncherShortcut {
            assertNotSame(caller, Thread.currentThread())
            true
        })
    }

    @Test
    fun unavailableServiceDoesNotBreakStartup() = runBlocking {
        assertFalse(updateLauncherShortcut { false })
        assertFalse(updateLauncherShortcut { throw NullPointerException("ShortcutManager") })
        assertFalse(updateLauncherShortcut { throw SecurityException() })
    }

    @Test(expected = CancellationException::class)
    fun propagatesCancellation() {
        runBlocking { updateLauncherShortcut { throw CancellationException() } }
    }
}
