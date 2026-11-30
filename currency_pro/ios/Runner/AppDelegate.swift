import AppTrackingTransparency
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
  private static var asked = false
  private static var status: Int?
  private static var waiters: [(Int) -> Void] = []

  static func request(_ completion: @escaping (Int) -> Void) {
    DispatchQueue.main.async {
      if let status {
        completion(status)
        return
      }
      waiters.append(completion)
      guard !asked else { return }
      asked = true
      askWhenActive(0)
    }
  }

  /// Apple swallows the ATT prompt unless the scene is already active.
  private static func askWhenActive(_ tries: Int) {
    let active = UIApplication.shared.connectedScenes.contains {
      $0.activationState == .foregroundActive
    }
    if !active && tries < 40 {
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
        askWhenActive(tries + 1)
      }
      return
    }
    if #available(iOS 14, *) {
      ATTrackingManager.requestTrackingAuthorization { value in
        finish(Int(value.rawValue))
      }
    } else {
      finish(3)
    }
  }

  private static func finish(_ value: Int) {
    status = value
    let callbacks = waiters
    waiters.removeAll()
    callbacks.forEach { $0(value) }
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
/// The SPM product must be `FirebaseInAppMessaging-Beta` (default UI +
/// resource bundle). `GADDelayAppMeasurementInit` also holds Analytics
/// until Mobile Ads starts, so IAM campaigns never fetch otherwise.
/// Display is wrapped so the Flutter window is key before the SDK presents.
final class IamHost: NSObject, InAppMessagingDisplay, InAppMessagingDisplayDelegate {
  static let shared = IamHost()

  private var defaultDisplay: InAppMessagingDisplay?
  private weak var sdkDelegate: InAppMessagingDisplayDelegate?
  private var currentMessage: InAppMessagingDisplayMessage?

  func start() {
    let iam = InAppMessaging.inAppMessaging()
    iam.automaticDataCollectionEnabled = true
    iam.messageDisplaySuppressed = false
    iam.delegate = self
    if defaultDisplay == nil, !(iam.messageDisplayComponent is IamHost) {
      defaultDisplay = iam.messageDisplayComponent
    }
    iam.messageDisplayComponent = self
    NSLog("[IAM] started hasDefaultDisplay=%d", defaultDisplay != nil ? 1 : 0)
  }

  func onForeground() {
    AdsHost.pinFlutterWindow()
    if let appDelegate = UIApplication.shared.delegate as? FlutterAppDelegate {
      appDelegate.window?.makeKeyAndVisible()
    }
    InAppMessaging.inAppMessaging().messageDisplaySuppressed = false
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
    onForeground()
    currentMessage = messageForDisplay
    sdkDelegate = displayDelegate
    NSLog("[IAM] display type=%ld", messageForDisplay.type.rawValue)
    if let defaultDisplay {
      defaultDisplay.displayMessage(
        messageForDisplay,
        displayDelegate: displayDelegate
      )
      return
    }
    presentFallback(messageForDisplay, displayDelegate: displayDelegate)
  }

  func displayError(for inAppMessage: InAppMessagingDisplayMessage, error: Error) {
    NSLog("[IAM] display error: %@", error.localizedDescription)
    if let sdkDelegate {
      presentFallback(inAppMessage, displayDelegate: sdkDelegate)
    }
  }

  private func clearPending() {
    currentMessage = nil
    sdkDelegate = nil
  }

  private func copy(from message: InAppMessagingDisplayMessage) -> (String, String) {
    if let modal = message as? InAppMessagingModalDisplay {
      return (modal.title, modal.bodyText ?? "")
    }
    if let card = message as? InAppMessagingCardDisplay {
      return (card.title, card.body ?? "")
    }
    if let banner = message as? InAppMessagingBannerDisplay {
      return (banner.title, banner.bodyText ?? "")
    }
    return ("CurrencyPro", "")
  }

  private func presentFallback(
    _ message: InAppMessagingDisplayMessage,
    displayDelegate: InAppMessagingDisplayDelegate
  ) {
    AdsHost.pinFlutterWindow()
    guard let presenter = AdsHost.topViewController() else {
      NSLog("[IAM] fallback skipped: no presenter")
      displayDelegate.displayError?(
        for: message,
        error: NSError(
          domain: "currencypro.iam",
          code: 1,
          userInfo: [NSLocalizedDescriptionKey: "No view controller for IAM"]
        )
      )
      return
    }
    let text = copy(from: message)
    let alert = UIAlertController(
      title: text.0.isEmpty ? "CurrencyPro" : text.0,
      message: text.1,
      preferredStyle: .alert
    )
    alert.addAction(
      UIAlertAction(title: "OK", style: .default) { _ in
        displayDelegate.messageDismissed?(message, dismissType: .typeUserTapClose)
        self.clearPending()
      }
    )
    presenter.present(alert, animated: true) {
      displayDelegate.impressionDetected?(for: message)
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
    if FirebaseApp.app() == nil {
      FirebaseApp.configure()
    }
    Crashlytics.crashlytics().setCrashlyticsCollectionEnabled(true)
    IamHost.shared.start()
    // GADDelayAppMeasurementInit also delays Firebase Analytics. IAM
    // campaigns only fetch after Mobile Ads starts.
    MobileAds.shared.start { _ in
      NSLog("[IAM] MobileAds started — Analytics/IAM can fetch")
    }
    // Firebase Messaging and flutter_local_notifications both need
    // notification callbacks; FlutterAppDelegate forwards them to every
    // plugin when it is the notification center delegate.
    UNUserNotificationCenter.current().delegate = self
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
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

  /// DebugView needs these UserDefaults *before* FirebaseApp.configure().
  /// Xcode already passes -FIRDebugEnabled; TestFlight uses the QA button.
  static func enableFirebaseDebugIfNeeded() {
    let args = ProcessInfo.processInfo.arguments
    let flagged = args.contains("-FIRDebugEnabled")
      || args.contains("-FIRAnalyticsDebugEnabled")
      || UserDefaults.standard.bool(forKey: "currencypro.firebase.debugview")
    #if DEBUG
    let debugBuild = true
    #else
    let debugBuild = false
    #endif
    if debugBuild || flagged {
      UserDefaults.standard.set(true, forKey: "/google/firebase/debug_mode")
      UserDefaults.standard.set(true, forKey: "/google/measurement/debug_mode")
    }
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
        UserDefaults.standard.set(true, forKey: "currencypro.firebase.debugview")
        UserDefaults.standard.set(true, forKey: "/google/firebase/debug_mode")
        UserDefaults.standard.set(true, forKey: "/google/measurement/debug_mode")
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
