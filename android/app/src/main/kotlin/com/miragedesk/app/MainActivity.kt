package com.miragedesk.app

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.Surface
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.core.view.WindowCompat
import com.miragedesk.app.bridge.MirageNative
import com.miragedesk.app.data.MirageStore
import com.miragedesk.app.ui.FileTransferScreen
import com.miragedesk.app.ui.MainScreen
import com.miragedesk.app.ui.RemoteScreen
import com.miragedesk.app.ui.TerminalScreen
import com.miragedesk.app.ui.theme.MirageColors
import com.miragedesk.app.ui.theme.MirageDeskTheme

sealed class AppRoute {
    data object Main : AppRoute()
    data class Remote(
        val uuid: String,
        val title: String,
        val protocol: String,
        val peerId: String = "",
    ) : AppRoute()
    data class Terminal(
        val uuid: String,
        val title: String,
    ) : AppRoute()
    data class Files(
        val uuid: String,
        val peerId: String,
    ) : AppRoute()
}

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        WindowCompat.setDecorFitsSystemWindows(window, true)
        MirageNative.ensureInitialized(applicationContext)
        val store = MirageStore(applicationContext)

        setContent {
            MirageDeskTheme {
                var route by remember { mutableStateOf<AppRoute>(AppRoute.Main) }
                Surface(
                    modifier = Modifier.fillMaxSize(),
                    color = MirageColors.BgCanvas,
                ) {
                    when (val r = route) {
                        AppRoute.Main -> MainScreen(
                            store = store,
                            onOpenRemote = { uuid, profile ->
                                route = AppRoute.Remote(
                                    uuid = uuid,
                                    title = profile.displayTitle(),
                                    protocol = profile.protocol.lowercase(),
                                    peerId = if (profile.protocol.equals("rustdesk", true)) profile.host else "",
                                )
                            },
                            onOpenTerminal = { uuid, profile ->
                                route = AppRoute.Terminal(
                                    uuid = uuid,
                                    title = profile.displayTitle(),
                                )
                            },
                            onOpenFiles = { uuid, peerId ->
                                route = AppRoute.Files(uuid = uuid, peerId = peerId)
                            },
                        )

                        is AppRoute.Remote -> RemoteScreen(
                            uuid = r.uuid,
                            title = r.title,
                            protocol = r.protocol,
                            peerId = r.peerId,
                            store = store,
                            onExit = {
                                MirageNative.deinitVideo(r.uuid)
                                MirageNative.sessionClose(r.uuid)
                                route = AppRoute.Main
                            },
                        )

                        is AppRoute.Terminal -> TerminalScreen(
                            uuid = r.uuid,
                            title = r.title,
                            store = store,
                            onExit = {
                                MirageNative.sessionClose(r.uuid)
                                route = AppRoute.Main
                            },
                        )

                        is AppRoute.Files -> FileTransferScreen(
                            uuid = r.uuid,
                            peerId = r.peerId,
                            onExit = {
                                MirageNative.sessionClose(r.uuid)
                                route = AppRoute.Main
                            },
                        )
                    }
                }
            }
        }
    }
}
