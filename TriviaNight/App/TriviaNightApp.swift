import SwiftUI
import UIKit

@main
struct TriviaNightApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    private let model: AppModel

    init() {
        // CI screenshots: launch with `-uiDemo setup|teams|questions|saved|splash|game|timeup|answer|host|room|scorecard|dashboard|tiebreaker|end`.
        if let demo = UserDefaults.standard.string(forKey: "uiDemo") {
            let m = AppModel(history: PlayHistory(url: nil), store: SavedGamesStore(url: nil), customStore: CustomQuestionStore(url: nil))
            m.applyDemo(demo)
            AppModel.shared = m
        }
        model = AppModel.shared
    }

    var body: some Scene {
        WindowGroup {
            if model.demoPanel == "room" {
                RoomRootView(model: model)   // CI screenshot of what the TV shows
            } else {
                RootView(model: model)
                    .preferredColorScheme(.dark)
            }
        }
    }
}

/// The host's device.
struct RootView: View {
    let model: AppModel
    /// A copy shown on the TV when the host chose to show the whole screen there.
    var tvCopy = false

    /// With a TV on its own window, the device becomes the private host screen during play.
    private var role: DisplayRole { model.hostScreenActive && !tvCopy ? .host : .mirrored }

    var body: some View {
        ZStack {
            BackgroundView()
            switch model.screen {
            case .setup: SetupView(model: model).transition(.opacity)
            case .splash: SplashView(model: model, role: role).transition(.opacity)
            case .game:
                Group {
                    if role == .host { HostGameView(model: model) } else { GameView(model: model, role: role) }
                }
                .transition(.opacity)
            case .scorecard: ScorecardView(model: model, role: role).transition(.opacity)
            case .tiebreaker: TiebreakerView(model: model, role: role).transition(.opacity)
            case .end: EndView(model: model, role: role).transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: model.screen)
        .allowsHitTesting(!tvCopy)
        .statusBarHidden(model.screen != .setup && role == .mirrored)
        .persistentSystemOverlays(model.screen == .setup || role == .host ? .automatic : .hidden)
        .onChange(of: model.screen, initial: true) { _, screen in
            // Keep the screen awake while a game is on the TV.
            UIApplication.shared.isIdleTimerDisabled = screen != .setup
        }
        .background { if !tvCopy { TVAccessoryRegistrar() } }
    }
}

/// The TV, when the app has its own window there: the room's view, no controls.
struct RoomRootView: View {
    let model: AppModel

    var body: some View {
        Group {
            if model.preferMirror {
                RootView(model: model, tvCopy: true)
            } else {
                ZStack {
                    BackgroundView()
                    switch model.screen {
                    case .setup: RoomIdleView().transition(.opacity)
                    case .splash: SplashView(model: model, role: .room).transition(.opacity)
                    case .game: GameView(model: model, role: .room).transition(.opacity)
                    case .scorecard: ScorecardView(model: model, role: .room).transition(.opacity)
                    case .tiebreaker: TiebreakerView(model: model, role: .room).transition(.opacity)
                    case .end: EndView(model: model, role: .room).transition(.opacity)
                    }
                }
                .animation(.easeInOut(duration: 0.25), value: model.screen)
            }
        }
        .preferredColorScheme(.dark)
    }
}

// MARK: - Second screen

/// Puts the room's view on an AirPlay or HDMI display instead of mirroring the device,
/// the way Keynote shows slides on the projector and presenter notes on the device.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let config = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        if connectingSceneSession.role == .windowExternalDisplayNonInteractive {
            config.delegateClass = TVSceneDelegate.self
        }
        return config
    }
}

final class TVSceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: windowScene)
        let host = UIHostingController(rootView: RoomRootView(model: AppModel.shared))
        host.view.backgroundColor = UIColor(red: 14 / 255, green: 17 / 255, blue: 36 / 255, alpha: 1)
        window.rootViewController = host
        window.isHidden = false
        self.window = window
        AppModel.shared.externalDisplayConnected = true
    }

    func sceneDidDisconnect(_ scene: UIScene) {
        window = nil
        AppModel.shared.externalDisplayConnected = false
        AppModel.shared.showScoresOnTV = false
    }
}

/// From iOS 27 the system only offers the TV scene to apps that register a scene accessory,
/// so the host screen registers one. iOS 26 and earlier offer the scene on their own (see AppDelegate).
struct TVAccessoryRegistrar: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> UIViewController { TVAccessoryViewController() }
    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {}
}

final class TVAccessoryViewController: UIViewController {
    private var registration: Any?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        if #available(iOS 27.0, *) {
            let configuration = UISceneConfiguration(name: nil, sessionRole: .windowExternalDisplayNonInteractive)
            configuration.delegateClass = TVSceneDelegate.self
            registration = registerSceneAccessory(UISceneAccessory.externalNonInteractive(sceneConfiguration: configuration))
        }
    }
}
