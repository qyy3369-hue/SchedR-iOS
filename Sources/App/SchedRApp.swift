import SwiftUI
import UIKit
import EventKit

@main
struct SchedRApp: App {
    @StateObject private var appState = AppState()
    @Environment(\.scenePhase) private var scenePhase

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
                .task {
                    await appState.refreshExamReminders(interactive: false)
                }
                .onChange(of: scenePhase) { phase in
                    if phase == .active {
                        appState.syncCourseCalendar()
                        Task { await appState.refreshExamReminders(interactive: false) }
                    } else if phase == .background {
                        appState.scheduleCampusRefresh()
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: .EKEventStoreChanged)) { _ in
                    guard scenePhase == .active else { return }
                    appState.syncCourseCalendar()
                    Task { await appState.refreshExamReminders(interactive: false) }
                }
        }
        .backgroundTask(.appRefresh(AppState.courseRefreshTaskID)) {
            await appState.refreshCampusInBackground()
        }
    }
}

private struct RootContainerView: View {
    @EnvironmentObject private var app: AppState

    var body: some View {
        ZStack {
            Color(uiColor: .systemBackground)
                .ignoresSafeArea()

            Group {
                if !app.settings.welcomeCompleted {
                    WelcomeView()
                } else if !app.isLoggedIn && !app.settings.guestMode {
                    LoginView()
                } else {
                    MainTabView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .sheet(item: Binding(
            get: { app.urpVerification },
            set: { if $0 == nil { app.cancelURPVerification() } }
        )) { request in
            URPVerificationSheet(request: request)
        }
        .sheet(isPresented: $app.showCourseCalendarPicker) {
            CourseCalendarPicker()
        }
        .overlay(alignment: .top) {
            if let msg = app.toastMessage {
                Text(msg)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.black.opacity(0.82), in: Capsule())
                    .shadow(color: .black.opacity(0.18), radius: 8, y: 4)
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .allowsHitTesting(false)
            }
        }
        .animation(.easeOut(duration: 0.22), value: app.toastMessage)
    }
}
