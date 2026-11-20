import AppTrackingTransparency
import Flutter
import GoogleMobileAds
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  override func scene(
    _ scene: UIScene,
    willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions
  ) {
    super.scene(scene, willConnectTo: session, options: connectionOptions)
    NativeAppOpenAd.shared.attach(scene)
    NativeAppOpenAd.shared.startIfNeeded()
  }

  override func sceneDidBecomeActive(_ scene: UIScene) {
    super.sceneDidBecomeActive(scene)
    NativeAppOpenAd.shared.attach(scene)
    NativeAppOpenAd.shared.handleBecomeActive()
  }

  override func sceneDidEnterBackground(_ scene: UIScene) {
    super.sceneDidEnterBackground(scene)
    NativeAppOpenAd.shared.handleBackground()
  }
}

/// Loads and presents AdMob app-open ads.
///
/// Flutter UIScene has no `keyWindow`, so `present(from: nil)` and the
/// Flutter plugin both fail. This presenter uses a dedicated overlay window
/// whose root view controller is always in the hierarchy.
final class NativeAppOpenAd: NSObject, FullScreenContentDelegate {
  static let shared = NativeAppOpenAd()

  weak var window: UIWindow?
  weak var scene: UIWindowScene?
  var muted = false
  private(set) var isReady = false

  private var ad: AppOpenAd?
  private var hostWindow: UIWindow?
  private var loading = false
  private var showing = false
  private var presenting = false
  private var started = false
  private var sdkStarted = false
  private var allowShow = false
  private var lastBackground: Date?
  private var loadTime: Date?

  private let liveUnitId = "ca-app-pub-9297250663056879/5823343673"
  private let sampleUnitId = "ca-app-pub-3940256099942544/5575463023"

  /// Live units only on a real App Store install. Xcode, IPA, and TestFlight
  /// either have no receipt or a sandbox receipt, and live units no-fill.
  private var unitId: String {
    #if DEBUG
    return sampleUnitId
    #else
    if Bundle.main.appStoreReceiptURL?.lastPathComponent == "receipt" {
      return liveUnitId
    }
    return sampleUnitId
    #endif
  }

  private var isProductionAppStore: Bool {
    Bundle.main.appStoreReceiptURL?.lastPathComponent == "receipt"
  }

  /// Premium mutes ads for real App Store users. Debug / TestFlight / IPA
  /// still show app-open so QA can verify the placement.
  private var blocked: Bool {
    muted && isProductionAppStore
  }

  func attach(_ scene: UIScene) {
    guard let windowScene = scene as? UIWindowScene else { return }
    self.scene = windowScene
    window =
      windowScene.windows.first(where: { $0.rootViewController is FlutterViewController })
      ?? windowScene.keyWindow
      ?? windowScene.windows.first
  }

  func handleBecomeActive() {
    startIfNeeded()
    guard allowShow, !blocked else { return }
    if let last = lastBackground, Date().timeIntervalSince(last) >= 2 {
      lastBackground = nil
      show()
    }
  }

  func handleBackground() {
    lastBackground = Date()
  }

  func startIfNeeded() {
    guard !started else { return }
    started = true
    AdsTracking.request { status in
      NSLog("[AppOpen] ATT status %d, starting SDK", status)
      self.startSdk()
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
      guard let self, !self.sdkStarted else { return }
      NSLog("[AppOpen] ATT wait timed out, starting SDK")
      self.startSdk()
    }
  }

  private func startSdk() {
    guard !sdkStarted else { return }
    sdkStarted = true
    MobileAds.shared.start { _ in
      NSLog("[AppOpen] SDK started")
      self.load()
    }
  }

  func enableAndShow() {
    NSLog(
      "[AppOpen] enableAndShow muted=%d blocked=%d hasAd=%d loading=%d showing=%d unit=%@",
      muted ? 1 : 0,
      blocked ? 1 : 0,
      ad != nil ? 1 : 0,
      loading ? 1 : 0,
      showing ? 1 : 0,
      unitId
    )
    allowShow = true
    startIfNeeded()
    if blocked {
      NSLog("[AppOpen] skipped: premium on App Store build")
      return
    }
    show()
  }

  func load() {
    if blocked || loading || ad != nil { return }
    loading = true
    isReady = false
    let id = unitId
    NSLog("[AppOpen] loading %@", id)
    Task { @MainActor [weak self] in
      guard let self else { return }
      do {
        let loaded = try await AppOpenAd.load(with: id, request: Request())
        self.loading = false
        loaded.fullScreenContentDelegate = self
        self.ad = loaded
        self.loadTime = Date()
        self.isReady = true
        NSLog("[AppOpen] loaded")
        if self.allowShow && !self.blocked {
          self.show()
        }
      } catch {
        self.loading = false
        NSLog("[AppOpen] failed: %@", error.localizedDescription)
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { self.load() }
      }
    }
  }

  func show() {
    if blocked || showing || presenting { return }
    guard let ad else {
      load()
      return
    }
    if let loadTime, Date().timeIntervalSince(loadTime) > 4 * 3600 {
      self.ad = nil
      isReady = false
      load()
      return
    }
    guard let presenter = topViewController() else {
      NSLog("[AppOpen] no view controller yet, retrying")
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { self.show() }
      return
    }
    if presenter.isBeingDismissed || presenter.isBeingPresented {
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { self.show() }
      return
    }
    showing = true
    NSLog("[AppOpen] presenting from %@", String(describing: type(of: presenter)))
    ad.present(from: presenter)
    // Safety: if the SDK never calls back, don't block future shows forever.
    DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
      if self.showing && self.ad === ad && !self.isReady { return }
      if self.showing && self.ad === ad {
        NSLog("[AppOpen] no present callback after 5s, resetting")
        self.showing = false
      }
    }
  }

  private func topViewController() -> UIViewController? {
    var controller = window?.rootViewController
    if controller == nil {
      let windowScene =
        scene
        ?? UIApplication.shared.connectedScenes
          .compactMap { $0 as? UIWindowScene }
          .first(where: { $0.activationState == .foregroundActive })
      controller =
        windowScene?.windows.first(where: { $0.rootViewController is FlutterViewController })?
        .rootViewController
        ?? windowScene?.keyWindow?.rootViewController
        ?? windowScene?.windows.first?.rootViewController
    }
    while let presented = controller?.presentedViewController {
      controller = presented
    }
    return controller
  }

  private func makePresenter() -> UIViewController? {
    let windowScene =
      scene
      ?? UIApplication.shared.connectedScenes
        .compactMap { $0 as? UIWindowScene }
        .first(where: { $0.activationState == .foregroundActive })
    guard let windowScene else { return nil }

    let overlay = UIWindow(windowScene: windowScene)
    overlay.backgroundColor = .clear
    overlay.windowLevel = UIWindow.Level.alert + 1
    overlay.frame = windowScene.coordinateSpace.bounds
    let host = UIViewController()
    host.view.backgroundColor = .clear
    overlay.rootViewController = host
    overlay.makeKeyAndVisible()
    hostWindow = overlay
    return host
  }

  private func teardownHost() {
    presenting = false
    showing = false
    hostWindow?.isHidden = true
    hostWindow = nil
    window?.makeKeyAndVisible()
  }

  func adWillPresentFullScreenContent(_ ad: FullScreenPresentingAd) {
    presenting = false
    showing = true
    NSLog("[AppOpen] will present")
  }

  func adDidRecordImpression(_ ad: FullScreenPresentingAd) {
    NSLog("[AppOpen] showed")
  }

  func adDidDismissFullScreenContent(_ ad: FullScreenPresentingAd) {
    NSLog("[AppOpen] dismissed")
    teardownHost()
    self.ad = nil
    isReady = false
    load()
  }

  func ad(
    _ ad: FullScreenPresentingAd,
    didFailToPresentFullScreenContentWithError error: Error
  ) {
    NSLog("[AppOpen] show failed: %@", error.localizedDescription)
    teardownHost()
    self.ad = nil
    isReady = false
    load()
  }
}
