package com.follow.clash.plugins

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

internal suspend fun updateLauncherShortcut(publish: () -> Boolean): Boolean =
    withContext(Dispatchers.IO) {
        try {
            publish()
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (_: Exception) {
            false
        }
    }
