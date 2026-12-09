import AppTrackingTransparency
import FirebaseAnalytics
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
    AdsHost.pinFlutterWindow(scene)
    NativeAppOpenAd.shared.attach(scene)
  }

  override func sceneDidBecomeActive(_ scene: UIScene) {
    super.sceneDidBecomeActive(scene)
    Analytics.setAnalyticsCollectionEnabled(true)
    AnalyticsSession.arm()
    AdsHost.pinFlutterWindow(scene)
    NativeAppOpenAd.shared.attach(scene)
    AdsTracking.onBecameActive()
    IamHost.shared.onForeground()
  }

  override func sceneDidEnterBackground(_ scene: UIScene) {
    super.sceneDidEnterBackground(scene)
    NativeAppOpenAd.shared.handleBackground()
  }
}

/// Pins the Flutter window so AdMob can present full-screen ads from a
/// UIScene app (AppDelegate.window is otherwise nil).
enum AdsHost {
  static func pinFlutterWindow(_ scene: UIScene? = nil) {
    let windowScene =
      (scene as? UIWindowScene)
      ?? UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .first(where: { $0.activationState == .foregroundActive })
      ?? UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }.first
    let sceneWindow =
      windowScene?.windows.first(where: { $0.rootViewController is FlutterViewController })
      ?? windowScene?.keyWindow
      ?? windowScene?.windows.first
    guard let sceneWindow else { return }
    if let appDelegate = UIApplication.shared.delegate as? FlutterAppDelegate {
      appDelegate.window = sceneWindow
    }
    // google_mobile_ads presents the UMP consent form (and full-screen ads)
    // from UIApplication.keyWindow.rootViewController. If another window
    // (IAM overlay, system sheet) is still key, the form has no presenter
    // and fails without any UI — so hand key status back to Flutter.
    if !sceneWindow.isKeyWindow, !sceneWindow.isHidden,
      sceneWindow.rootViewController is FlutterViewController
    {
      sceneWindow.makeKey()
    }
  }

  static func topViewController() -> UIViewController? {
    pinFlutterWindow()
    let windowScene =
      UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .first(where: { $0.activationState == .foregroundActive })
      ?? UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }.first
    var controller =
      windowScene?.windows.first(where: { $0.rootViewController is FlutterViewController })?
      .rootViewController
      ?? windowScene?.keyWindow?.rootViewController
      ?? windowScene?.windows.first?.rootViewController
    while let presented = controller?.presentedViewController,
      !presented.isBeingDismissed
    {
      controller = presented
    }
    return controller
  }

  static func adsBool(_ value: Any?) -> Bool? {
    if value == nil { return nil }
    if let b = value as? Bool { return b }
    if let n = value as? NSNumber { return n.boolValue }
    return nil
  }

  static func adsInt(_ value: Any?) -> Int? {
    if let v = value as? Int { return v }
    if let n = value as? NSNumber { return n.intValue }
    return nil
  }
}

/// Loads and presents AdMob App Open ads on iOS.
///
/// Flutter's UIScene setup has no key window for the AdMob plugin, so App
/// Open is presented natively from the Flutter view controller.
///
/// Rules (all values come from Remote Config via Dart `configureAppOpen`):
/// * Cold start: Dart calls `showAppOpen` when splash AND onboarding are gone.
/// * Return to app: only after at least `minBackgroundSec` in background.
/// * Never within `cooldownSec` of the last App Open (persisted across
///   launches), never while another full-screen ad is up, never within
///   `gapAfterFullscreenSec` after one closed.
/// * A show request expires after a few seconds: if the ad is not loaded
///   by then, it is NOT shown later in the middle of a screen.
/// * After an ad is dismissed the next one is only preloaded, never shown
///   immediately (the old code re-showed in a loop).
///
/// Logs use the `[AppOpen]` prefix (filter the Xcode console).
final class NativeAppOpenAd: NSObject, FullScreenContentDelegate {
  static let shared = NativeAppOpenAd()

  weak var window: UIWindow?
  weak var scene: UIWindowScene?
  var muted = false
  private(set) var isReady = false

  // Remote Config (defaults match RemoteConfigService.defaults).
  private var enabled = true
  private var resumeEnabled = true
  private var cooldown: TimeInterval = 0
  private var minBackground: TimeInterval = 2
  private var gapAfterFullscreen: TimeInterval = 0

  private var ad: AppOpenAd?
  private var loading = false
  private var showing = false
  private var started = false
  private var sdkStarted = false
  /// Becomes true once the first (cold start) request came from Dart, i.e.
  /// splash / onboarding are done. Resume ads are only allowed after that.
  private var coldStartDone = false
  private var lastBackground: Date?
  private var loadTime: Date?
  private var requestedUntil: Date?
  private var fullscreenBusy = false
  private var lastFullscreenClosed: Date?
  private var retryCount = 0

  private static let lastShownKey = "currencypro.appOpen.lastShown"
  /// Match Dart `_appOpenRequestWindow` so a splash load can still present
  /// after onboarding. Cold start keeps the request armed longer because
  /// live units often fill after the first attempt.
  private static let requestWindow: TimeInterval = 60
  private static let coldStartRequestWindow: TimeInterval = 180
  private var bypassLaunchGaps = false

  private let liveUnitId = "ca-app-pub-9297250663056879/6676762906"
  /// Dart [AdsService.appOpenAdUnitId] wins so iOS matches Android.
  private var configuredUnitId: String?

  private var unitId: String {
    if let configuredUnitId, !configuredUnitId.isEmpty {
      return configuredUnitId
    }
    return liveUnitId
  }

  /// Premium / reward mute applies on every iOS build, matching Android.
  private var blocked: Bool {
    muted || !enabled
  }

  private var lastShown: Date? {
    get {
      let t = UserDefaults.standard.double(forKey: NativeAppOpenAd.lastShownKey)
      guard t > 0 else { return nil }
      let date = Date(timeIntervalSince1970: t)
      // Ignore stamps from the future (device clock changed).
      return date > Date() ? nil : date
    }
    set {
      UserDefaults.standard.set(
        newValue?.timeIntervalSince1970 ?? 0,
        forKey: NativeAppOpenAd.lastShownKey)
    }
  }

  // MARK: - Configuration from Dart

  func configure(_ args: [String: Any]) {
    if let v = AdsHost.adsBool(args["enabled"]) { enabled = v }
    if let v = AdsHost.adsBool(args["resumeEnabled"]) { resumeEnabled = v }
    if let v = AdsHost.adsInt(args["cooldownSec"]) { cooldown = TimeInterval(max(0, v)) }
    if let v = AdsHost.adsInt(args["minBackgroundSec"]) {
      minBackground = TimeInterval(max(0, v))
    }
    if let v = AdsHost.adsInt(args["gapAfterFullscreenSec"]) {
      gapAfterFullscreen = TimeInterval(max(0, v))
    }
    if let id = args["unitId"] as? String, !id.isEmpty {
      configuredUnitId = id
    }
    NSLog(
      "[AppOpen] config enabled=%d resume=%d cooldown=%.0f minBackground=%.0f gap=%.0f muted=%d unit=%@",
      enabled ? 1 : 0, resumeEnabled ? 1 : 0, cooldown, minBackground,
      gapAfterFullscreen, muted ? 1 : 0, unitId)
    // Do not native-load here. Flutter InterstitialAdPreloader /
    // AppOpenAdPreloader own every request. configure() used to call
    // load() on every Remote Config sync and doubled iOS traffic.
  }

  func setFullscreenBusy(_ busy: Bool) {
    fullscreenBusy = busy
  }

  // MARK: - Scene lifecycle

  func attach(_ scene: UIScene) {
    guard let windowScene = scene as? UIWindowScene else { return }
    self.scene = windowScene
    window =
      windowScene.windows.first(where: { $0.rootViewController is FlutterViewController })
      ?? windowScene.keyWindow
      ?? windowScene.windows.first
  }

  func handleBackground() {
    lastBackground = Date()
  }

  func handleBecomeActive() {
    startIfNeeded()
    // Always consume the background stamp. Becoming active after Control
    // Center, Face ID, a permission alert or the purchase sheet is NOT a
    // return to the app.
    guard let wentAway = lastBackground else { return }
    lastBackground = nil
    guard coldStartDone, resumeEnabled, !blocked else {
      NSLog(
        "[AppOpen] resume skipped coldStartDone=%d resume=%d blocked=%d",
        coldStartDone ? 1 : 0, resumeEnabled ? 1 : 0, blocked ? 1 : 0)
      return
    }
    let away = Date().timeIntervalSince(wentAway)
    if away < minBackground {
      NSLog("[AppOpen] resume skipped: away %.1fs < %.0fs", away, minBackground)
      return
    }
    bypassLaunchGaps = true
    request(reason: "resume", bypassCooldown: true)
  }

  // MARK: - SDK start / load

  func startIfNeeded() {
    guard !started else { return }
    started = true
  }

  private func startSdk() {
    sdkStarted = true
  }

  /// Flutter AppOpenAdPreloader is the only requester. Native load() used
  /// to race the preloader and retry every failure, which is why iOS
  /// logged repeated "ads failed to load" at launch.
  func load() {
    NSLog("[AppOpen] skip native load; Flutter Preload API owns requests")
  }

  // MARK: - Show

  /// Cold start, called from Dart (`showAppOpen`) when splash is gone.
  /// Native no longer loads or presents — pin the Flutter window so the
  /// Preload API ad can show().
  func enableAndShow() {
    coldStartDone = true
    startIfNeeded()
    AdsHost.pinFlutterWindow()
    NSLog("[AppOpen] native show is a no-op; Flutter presents the preloaded ad")
  }

  private func request(reason: String, bypassCooldown: Bool = false) {
    NSLog(
      "[AppOpen] request %@ muted=%d blocked=%d hasAd=%d loading=%d unit=%@",
      reason, muted ? 1 : 0, blocked ? 1 : 0, ad != nil ? 1 : 0, loading ? 1 : 0, unitId)
    if blocked {
      NSLog("[AppOpen] skipped: disabled by Remote Config or Premium")
      return
    }
    if !bypassCooldown, let last = lastShown {
      let since = Date().timeIntervalSince(last)
      if since < cooldown {
        NSLog("[AppOpen] skipped: cooldown, %.0fs left", cooldown - since)
        return
      }
    }
    requestedUntil = Date().addingTimeInterval(
      bypassLaunchGaps
        ? NativeAppOpenAd.coldStartRequestWindow : NativeAppOpenAd.requestWindow)
    tryShow()
  }

  private func tryShow() {
    guard let until = requestedUntil else { return }
    if Date() > until {
      requestedUntil = nil
      NSLog("[AppOpen] request expired before the ad loaded; not showing late")
      return
    }
    if blocked || showing { return }
    if fullscreenBusy {
      NSLog("[AppOpen] waiting: another full-screen ad is up")
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
        self?.tryShow()
      }
      return
    }
    if !bypassLaunchGaps, gapAfterFullscreen > 0, let closed = lastFullscreenClosed {
      let wait = gapAfterFullscreen - Date().timeIntervalSince(closed)
      if wait > 0 {
        NSLog("[AppOpen] waiting %.1fs after another ad", wait)
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
          self?.tryShow()
        }
        return
      }
    }
    guard let ad else {
      NSLog("[AppOpen] no native ad; Flutter Preload API will show")
      return
    }
    if let loadTime, Date().timeIntervalSince(loadTime) > 4 * 3600 {
      NSLog("[AppOpen] cached ad expired; Flutter Preload API will refill")
      self.ad = nil
      isReady = false
      return
    }
    if let scene {
      attach(scene)
    }
    AdsHost.pinFlutterWindow(scene)
    guard let presenter = AdsHost.topViewController(), presenter.view.window != nil else {
      NSLog("[AppOpen] no view controller yet, retrying")
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
        self?.tryShow()
      }
      return
    }
    if presenter.isBeingDismissed || presenter.isBeingPresented {
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
        self?.tryShow()
      }
      return
    }
    showing = true
    didPresent = false
    NSLog("[AppOpen] presenting from %@", String(describing: type(of: presenter)))
    ad.present(from: presenter)
    // Keep the request until willPresent. Silent present failures used to
    // drop requestedUntil, so a reload never showed.
    DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
      guard let self, self.showing, self.ad === ad, !self.didPresent else { return }
      NSLog("[AppOpen] no present callback after 5s")
      self.showing = false
      self.ad = nil
      self.isReady = false
    }
  }

  private var didPresent = false

  // MARK: - FullScreenContentDelegate

  func adWillPresentFullScreenContent(_ ad: FullScreenPresentingAd) {
    showing = true
    didPresent = true
    requestedUntil = nil
    bypassLaunchGaps = false
    NSLog("[AppOpen] will present")
    AdsBridge.send("appOpenPresented")
  }

  func adDidRecordImpression(_ ad: FullScreenPresentingAd) {
    NSLog("[AppOpen] impression")
  }

  func adDidDismissFullScreenContent(_ ad: FullScreenPresentingAd) {
    NSLog("[AppOpen] dismissed")
    // Cooldown starts when the ad is closed, not when it starts playing.
    lastShown = Date()
    showing = false
    didPresent = false
    lastFullscreenClosed = Date()
    requestedUntil = nil
    self.ad = nil
    isReady = false
    AdsBridge.send("appOpenDismissed")
  }

  func ad(
    _ ad: FullScreenPresentingAd,
    didFailToPresentFullScreenContentWithError error: Error
  ) {
    NSLog("[AppOpen] show failed: %@", error.localizedDescription)
    showing = false
    didPresent = false
    self.ad = nil
    isReady = false
    AdsBridge.send("appOpenFailed")
  }
}

/// Flutter's InterstitialAd.show() cannot find a view controller on UIScene
/// iOS. Load and present from the same Flutter VC as App Open, using the
/// unit id Dart sends (iOS test or live, matching Android placement).
final class NativeInterstitialAd: NSObject, FullScreenContentDelegate {
  static let shared = NativeInterstitialAd()

  var muted = false
  private var enabled = true
  private var unitId = "ca-app-pub-9297250663056879/3151067978"
  private var ad: InterstitialAd?
  private var loading = false
  private var showing = false
  private var started = false
  private var sdkStarted = false
  private var requestedUntil: Date?
  private var retryCount = 0

  func configure(_ args: [String: Any]) {
    if let v = AdsHost.adsBool(args["enabled"]) { enabled = v }
    if let id = args["unitId"] as? String, !id.isEmpty {
      unitId = id
    }
    NSLog("[Inter] config enabled=%d muted=%d unit=%@", enabled ? 1 : 0, muted ? 1 : 0, unitId)
  }

  func startIfNeeded() {
    guard !started else { return }
    started = true
  }

  func prepare() {
    startIfNeeded()
  }

  func enableAndShow() {
    startIfNeeded()
    AdsHost.pinFlutterWindow()
    NSLog("[Inter] native show is a no-op; Flutter presents the preloaded ad")
  }

  private var blocked: Bool { muted || !enabled }

  private func startSdk() {
    sdkStarted = true
  }

  func load() {
    NSLog("[Inter] skip native load; Flutter Preload API owns requests")
  }

  private func tryShow() {
    guard let until = requestedUntil else { return }
    if Date() > until {
      requestedUntil = nil
      NSLog("[Inter] request expired before the ad loaded")
      AdsBridge.send("interstitialFailed")
      return
    }
    if blocked || showing { return }
    AdsHost.pinFlutterWindow()
    guard let ad else {
      NSLog("[Inter] no native ad; Flutter Preload API will show")
      return
    }
    guard let presenter = AdsHost.topViewController(), presenter.view.window != nil else {
      NSLog("[Inter] no view controller yet, retrying")
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
        self?.tryShow()
      }
      return
    }
    if presenter.isBeingDismissed || presenter.isBeingPresented {
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
        self?.tryShow()
      }
      return
    }
    showing = true
    NSLog("[Inter] presenting from %@", String(describing: type(of: presenter)))
    ad.present(from: presenter)
  }

  func adWillPresentFullScreenContent(_ ad: FullScreenPresentingAd) {
    showing = true
    requestedUntil = nil
    NSLog("[Inter] will present")
    AdsBridge.send("interstitialPresented")
  }

  func adDidDismissFullScreenContent(_ ad: FullScreenPresentingAd) {
    NSLog("[Inter] dismissed")
    showing = false
    requestedUntil = nil
    self.ad = nil
    AdsBridge.send("interstitialDismissed")
  }

  func ad(
    _ ad: FullScreenPresentingAd,
    didFailToPresentFullScreenContentWithError error: Error
  ) {
    NSLog("[Inter] show failed: %@", error.localizedDescription)
    showing = false
    self.ad = nil
    AdsBridge.send("interstitialFailed")
  }
}
