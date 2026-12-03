package local.guzq.claudepanel

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.rememberNavController

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        setContent {
            ClaudePanelTheme {
                AppNavigation()
            }
        }
    }
}

@Composable
private fun AppNavigation(vm: AppViewModel = viewModel()) {
    val navController = rememberNavController()
    NavHost(navController = navController, startDestination = "home") {
        composable("home") {
            HomeScreen(
                vm = vm,
                onOpenTerminal = { navController.navigate("terminal") },
                onOpenSession = { navController.navigate("session") }
            )
        }
        composable("session") {
            SessionScreen(
                vm = vm,
                onBack = {
                    vm.closeSession()
                    vm.refresh()
                    navController.popBackStack()
                }
            )
        }
        composable("terminal") {
            TerminalScreen(
                vm = vm,
                onBack = {
                    vm.terminalRequest = null
                    vm.refresh()
                    navController.popBackStack()
                }
            )
        }
    }
}
