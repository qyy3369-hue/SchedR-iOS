import SwiftUI

@main
struct SchedRApp: App {
    @StateObject private var appState = AppState()

    private var preferredScheme: ColorScheme? {
        switch appState.settings.themeMode {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    var body: some Scene {
        WindowGroup {
            RootContainerView()
                .environmentObject(appState)
                .preferredColorScheme(preferredScheme)
                .task {
                    await appState.onAppLaunch()
                }
        }
    }
}

private struct RootContainerView: View {
    @EnvironmentObject private var app: AppState

    var body: some View {
        ZStack {
            if !app.settings.welcomeCompleted {
                WelcomeView()
            } else if !app.isLoggedIn && !app.settings.guestMode {
                LoginView()
            } else {
                MainTabView()
            }

            // Global floating toast
            if let msg = app.toastMessage {
                VStack {
                    Text(msg)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(.black.opacity(0.82), in: Capsule())
                        .shadow(radius: 8)
                        .padding(.top, 12)
                    Spacer()
                }
                .transition(.move(edge: .top).combined(with: .opacity))
                .animation(.easeOut(duration: 0.22), value: app.toastMessage)
                .zIndex(999)
            }
        }
    }
}
