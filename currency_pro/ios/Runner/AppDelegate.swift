import AppTrackingTransparency
import FirebaseAnalytics
import FirebaseCore
import FirebaseCrashlytics
import FirebaseInAppMessaging
import GoogleMobileAds
// FirebaseApp.configure() is the official Crashlytics / IAM / RC entry.
import Flutter
import UIKit
import UserNotifications
import google_mobile_ads

enum AdsTracking {
  private static var status: Int?
  private static var waiters: [(Int) -> Void] = []
  private static var presenting = false
  private static var adsStarted = false

  static func request(_ completion: @escaping (Int) -> Void) {
    DispatchQueue.main.async {
      if let status, status != 0 {
        completion(status)
        startMobileAdsIfNeeded()
        return
      }
      waiters.append(completion)
      guard !presenting else { return }
      presentWhenReady()
    }
  }

  /// Do not present ATT here. sceneDidBecomeActive fires during launch
  /// and again while the dialog is up, which cancelled the prompt.
  static func onBecameActive() {
    DispatchQueue.main.async {
      if let status, status != 0 {
        startMobileAdsIfNeeded()
      }
    }
  }

  private static func presentWhenReady() {
    presenting = true
    waitForActiveThenAsk(0)
  }

  private static func waitForActiveThenAsk(_ tries: Int) {
    let active = UIApplication.shared.connectedScenes.contains {
      $0.activationState == .foregroundActive
    }
    if !active {
      if tries < 100 {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
          waitForActiveThenAsk(tries + 1)
        }
        return
      }
      presenting = false
      finish(0)
      return
    }
    // Short beat after the scene is active so UMP can finish dismissing
    // before ATT, and Apple will actually present the prompt.
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
      ask()
    }
  }

  private static func ask() {
    if #available(iOS 14, *) {
      let current = ATTrackingManager.trackingAuthorizationStatus
      if current != .notDetermined {
        finish(Int(current.rawValue))
        return
      }
      NSLog("[ATT] requesting tracking authorization")
      ATTrackingManager.requestTrackingAuthorization { value in
        DispatchQueue.main.async {
          NSLog("[ATT] status %d", value.rawValue)
          finish(Int(value.rawValue))
        }
      }
    } else {
      finish(3)
    }
  }

  private static func finish(_ value: Int) {
    presenting = false
    if value != 0 {
      status = value
    }
    let callbacks = waiters
    waiters.removeAll()
    callbacks.forEach { $0(value) }
    if value != 0 {
      startMobileAdsIfNeeded()
    }
  }

  /// GADDelayAppMeasurementInit is true, so AdMob must start after ATT.
  private static func startMobileAdsIfNeeded() {
    guard !adsStarted else { return }
    adsStarted = true
    MobileAds.shared.start { _ in
      NSLog("[Ads] MobileAds started after ATT")
    }
  }
}

enum AdsBridge {
  static var channel: FlutterMethodChannel?

  static func send(_ method: String, _ arguments: Any? = nil) {
    DispatchQueue.main.async {
      channel?.invokeMethod(method, arguments: arguments)
    }
  }
}

/// Firebase In-App Messaging on Flutter UIScene iOS.
///
/// Test-on-device used to crash on the next launch: the SDK calls
/// `displayMessage` off the main thread and we presented on the Flutter
/// view controller before the engine had a window. Campaigns now show on a
/// dedicated alert-level window after a short delay.
final class IamHost: NSObject, InAppMessagingDisplay {
  static let shared = IamHost()

  /// FIRIAMSDKModeTesting. Must be written before `FirebaseApp.configure()`.
  private static let sdkModeKey = "firebase-iam-sdk-mode"
  private static let autoCollectKey = "firebase-iam-sdk-auto-data-collection"

  private var overlayWindow: UIWindow?

  static func prepareBeforeFirebase() {
    let defaults = UserDefaults.standard
    defaults.set(true, forKey: autoCollectKey)
    if !isAppStoreProduction {
      // 1 = Testing Instance — fetch on every foreground (not once a day).
      defaults.set(1, forKey: sdkModeKey)
      NSLog("[IAM] testing fetch mode on (Debug/TestFlight)")
    }
    defaults.synchronize()
  }

  private static var isAppStoreProduction: Bool {
    Bundle.main.appStoreReceiptURL?.lastPathComponent == "receipt"
  }

  func start() {
    let iam = InAppMessaging.inAppMessaging()
    iam.automaticDataCollectionEnabled = true
    iam.messageDisplaySuppressed = false
    iam.messageDisplayComponent = self
    NSLog("[IAM] display hooked")
  }

  func onForeground() {
    let iam = InAppMessaging.inAppMessaging()
    iam.messageDisplaySuppressed = false
    iam.messageDisplayComponent = self
  }

  func trigger(_ event: String) {
    onForeground()
    NSLog("[IAM] triggerEvent %@", event)
    InAppMessaging.inAppMessaging().triggerEvent(event)
  }

  func displayMessage(
    _ messageForDisplay: InAppMessagingDisplayMessage,
    displayDelegate: InAppMessagingDisplayDelegate
  ) {
    NSLog("[IAM] display %@", String(describing: type(of: messageForDisplay)))
    DispatchQueue.main.async { [weak self] in
      self?.showOverlay(
        messageForDisplay,
        displayDelegate: displayDelegate,
        tries: 0
      )
    }
  }

  private func copy(from message: InAppMessagingDisplayMessage) -> (String, String) {
    if let modal = message as? InAppMessagingModalDisplay {
      return (Self.nonEmpty(modal.title), modal.bodyText ?? "")
    }
    if let card = message as? InAppMessagingCardDisplay {
      return (Self.nonEmpty(card.title), card.body ?? "")
    }
    if let banner = message as? InAppMessagingBannerDisplay {
      return (Self.nonEmpty(banner.title), banner.bodyText ?? "")
    }
    return ("CurrencyPro", "In-app message")
  }

  private static func nonEmpty(_ value: String?) -> String {
    let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    return trimmed.isEmpty ? "CurrencyPro" : trimmed
  }

  private func showOverlay(
    _ message: InAppMessagingDisplayMessage,
    displayDelegate: InAppMessagingDisplayDelegate,
    tries: Int
  ) {
    if overlayWindow != nil { return }
    let scene =
      UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .first(where: { $0.activationState == .foregroundActive })
      ?? UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }.first
    guard let scene else {
      if tries < 20 {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
          self?.showOverlay(message, displayDelegate: displayDelegate, tries: tries + 1)
        }
      }
      return
    }
    let host = UIViewController()
    host.view.backgroundColor = UIColor.black.withAlphaComponent(0.35)
    let window = UIWindow(windowScene: scene)
    window.windowLevel = UIWindow.Level.alert + 1
    window.backgroundColor = .clear
    window.rootViewController = host
    overlayWindow = window
    window.makeKeyAndVisible()
    let text = copy(from: message)
    let alert = UIAlertController(
      title: text.0,
      message: text.1,
      preferredStyle: .alert
    )
    alert.addAction(
      UIAlertAction(title: "OK", style: .default) { [weak self] _ in
        displayDelegate.messageDismissed?(message, dismissType: .typeUserTapClose)
        self?.teardownOverlay()
      }
    )
    DispatchQueue.main.async {
      host.present(alert, animated: true) {
        displayDelegate.impressionDetected?(for: message)
      }
    }
  }

  private func teardownOverlay() {
    overlayWindow?.isHidden = true
    overlayWindow?.rootViewController = nil
    overlayWindow = nil
  }
}

enum AnalyticsSession {
  private static var armed = false

  static func arm() {
    Analytics.setAnalyticsCollectionEnabled(true)
    guard !armed else { return }
    armed = true
    // session_start is reserved — logEvent is dropped. 0.001s truncates to
    // 0 (= default 30 min). 1s expires the previous launch; restore 30 min
    // after the first sheet event has started the new session.
    // Flutter's setSessionTimeoutDuration must not be used on iOS: it
    // passes milliseconds as seconds (30 min → 20 days).
    Analytics.setSessionTimeoutInterval(1)
    DispatchQueue.main.asyncAfter(deadline: .now() + 10) {
      Analytics.setSessionTimeoutInterval(1800)
    }
  }
}

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    Self.enableFirebaseDebugIfNeeded()
    IamHost.prepareBeforeFirebase()
    if FirebaseApp.app() == nil {
      FirebaseApp.configure()
    }
    // Consent after configure — APIs before configure are no-ops, and
    // session_start is skipped forever if analytics_storage is still denied.
    Analytics.setConsent([
      .analyticsStorage: .granted,
      .adStorage: .granted,
      .adUserData: .granted,
      .adPersonalization: .granted,
    ])
    Analytics.setAnalyticsCollectionEnabled(true)
    AnalyticsSession.arm()
    Crashlytics.crashlytics().setCrashlyticsCollectionEnabled(true)
    if let appId = FirebaseApp.app()?.options.googleAppID {
      NSLog("[Crashlytics] collection on appId=%@", appId)
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 8) {
      IamHost.shared.start()
    }
    // UIScene registers Flutter plugins after this method returns. Apple
    // requires the UNUserNotificationCenter delegate before launch ends,
    // so Firebase Messaging must take it here (FlutterFire iOS example).
    FLTFirebaseMessagingPlugin.configureNotificationCenterDelegate()
    application.registerForRemoteNotifications()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  override func applicationDidBecomeActive(_ application: UIApplication) {
    super.applicationDidBecomeActive(application)
    AnalyticsSession.arm()
    AdsTracking.onBecameActive()
  }

  override func application(
    _ application: UIApplication,
    didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
  ) {
    NSLog("[Push] APNs token %lu bytes", UInt(deviceToken.count))
    super.application(application, didRegisterForRemoteNotificationsWithDeviceToken: deviceToken)
  }

  override func application(
    _ application: UIApplication,
    didFailToRegisterForRemoteNotificationsWithError error: Error
  ) {
    NSLog("[Push] APNs register failed: %@", error.localizedDescription)
    super.application(application, didFailToRegisterForRemoteNotificationsWithError: error)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    FLTGoogleMobileAdsPlugin.registerNativeAdFactory(
      engineBridge.pluginRegistry,
      factoryId: "native_media",
      nativeAdFactory: CurrencyNativeAdFactory()
    )
    let messenger = engineBridge.pluginRegistry
      .registrar(forPlugin: "CurrencyProNative")!
      .messenger()
    registerLinks(messenger)
    registerHaptics(messenger)
    registerAds(messenger)
    registerStore(messenger)
    registerCrashlytics(messenger)
  }

  private func registerCrashlytics(_ messenger: FlutterBinaryMessenger) {
    FlutterMethodChannel(
      name: "com.theoccess.currencypro/crashlytics",
      binaryMessenger: messenger
    ).setMethodCallHandler { call, result in
      guard call.method == "testCrash" else {
        result(FlutterMethodNotImplemented)
        return
      }
      fatalError("Crash was triggered")
    }
  }

  private func registerStore(_ messenger: FlutterBinaryMessenger) {
    FlutterMethodChannel(
      name: "com.theoccess.currencypro/store",
      binaryMessenger: messenger
    ).setMethodCallHandler { call, result in
      guard call.method == "isSandbox" else {
        result(FlutterMethodNotImplemented)
        return
      }
      if let url = Bundle.main.appStoreReceiptURL {
        result(url.lastPathComponent == "sandboxReceipt")
      } else {
        #if DEBUG
        result(true)
        #else
        result(false)
        #endif
      }
    }
  }

  /// DebugView must stay off for TestFlight / App Store. Leftover
  /// UserDefaults from an Xcode overlay would otherwise keep sending
  /// every event to DebugView.
  static func enableFirebaseDebugIfNeeded() {
    #if DEBUG
    let args = ProcessInfo.processInfo.arguments
    let flagged = args.contains("-FIRDebugEnabled")
      || args.contains("-FIRAnalyticsDebugEnabled")
      || UserDefaults.standard.bool(forKey: "currencypro.firebase.debugview")
    if flagged {
      UserDefaults.standard.set(true, forKey: "/google/firebase/debug_mode")
      UserDefaults.standard.set(true, forKey: "/google/measurement/debug_mode")
    }
    #else
    UserDefaults.standard.set(false, forKey: "currencypro.firebase.debugview")
    UserDefaults.standard.set(false, forKey: "/google/firebase/debug_mode")
    UserDefaults.standard.set(false, forKey: "/google/measurement/debug_mode")
    #endif
  }

  private func registerAds(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "com.theoccess.currencypro/ads",
      binaryMessenger: messenger
    )
    AdsBridge.channel = channel
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "requestTracking":
        AdsTracking.request { status in
          result(status)
        }
      case "pinWindow":
        AdsHost.pinFlutterWindow()
        result(nil)
      case "prepareAppOpen":
        NativeAppOpenAd.shared.startIfNeeded()
        result(nil)
      case "isAppOpenReady":
        result(NativeAppOpenAd.shared.isReady)
      case "showAppOpen":
        AdsHost.pinFlutterWindow()
        NativeAppOpenAd.shared.enableAndShow()
        result(nil)
      case "setAdsMuted":
        let muted = Self.adsBool(call.arguments)
        NativeAppOpenAd.shared.muted = muted
        NativeInterstitialAd.shared.muted = muted
        result(nil)
      case "configureAppOpen":
        if let args = call.arguments as? [String: Any] {
          NativeAppOpenAd.shared.configure(args)
        }
        result(nil)
      case "configureInterstitial":
        if let args = call.arguments as? [String: Any] {
          NativeInterstitialAd.shared.configure(args)
        }
        result(nil)
      case "prepareInterstitial":
        NativeInterstitialAd.shared.prepare()
        result(nil)
      case "showInterstitial":
        AdsHost.pinFlutterWindow()
        NativeInterstitialAd.shared.enableAndShow()
        result(nil)
      case "setFullscreenBusy":
        NativeAppOpenAd.shared.setFullscreenBusy(Self.adsBool(call.arguments))
        result(nil)
      case "enableDebugView":
        #if DEBUG
        UserDefaults.standard.set(true, forKey: "currencypro.firebase.debugview")
        UserDefaults.standard.set(true, forKey: "/google/firebase/debug_mode")
        UserDefaults.standard.set(true, forKey: "/google/measurement/debug_mode")
        #endif
        result(nil)
      case "triggerInAppMessage":
        let event = (call.arguments as? String) ?? "test_iam"
        IamHost.shared.trigger(event)
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  /// Flutter bools arrive as NSNumber on iOS. `as? Bool` then fails and
  /// Premium mute / App Open enable never applied.
  private static func adsBool(_ value: Any?) -> Bool {
    if let b = value as? Bool { return b }
    if let n = value as? NSNumber { return n.boolValue }
    return false
  }

  private func registerLinks(_ messenger: FlutterBinaryMessenger) {
    FlutterMethodChannel(
      name: "com.theoccess.currencypro/links",
      binaryMessenger: messenger
    ).setMethodCallHandler { call, result in
      guard call.method == "openUrl" else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard let raw = call.arguments as? String, let url = URL(string: raw) else {
        result(false)
        return
      }
      UIApplication.shared.open(url, options: [:]) { ok in
        result(ok)
      }
    }
  }

  private func registerHaptics(_ messenger: FlutterBinaryMessenger) {
    FlutterMethodChannel(
      name: "com.theoccess.currencypro/haptics",
      binaryMessenger: messenger
    ).setMethodCallHandler { call, result in
      guard call.method == "tick" else {
        result(FlutterMethodNotImplemented)
        return
      }
      let generator = UIImpactFeedbackGenerator(style: .medium)
      generator.prepare()
      generator.impactOccurred()
      result(nil)
    }
  }
}
