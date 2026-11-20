import AppTrackingTransparency
import Flutter
import GoogleMobileAds
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  override func sceneDidBecomeActive(_ scene: UIScene) {
    super.sceneDidBecomeActive(scene)
    if let windowScene = scene as? UIWindowScene {
      NativeAppOpenAd.shared.window =
        windowScene.windows.first(where: { $0.isKeyWindow })
        ?? windowScene.windows.first
    }
    NativeAppOpenAd.shared.handleBecomeActive()
  }

  override func sceneDidEnterBackground(_ scene: UIScene) {
    super.sceneDidEnterBackground(scene)
    NativeAppOpenAd.shared.handleBackground()
  }
}

/// Loads and presents AdMob app-open ads from the scene window.
///
/// Flutter's plugin calls `presentFromRootViewController:nil`, which fails
/// under UIScene because there is no `keyWindow`. This presenter uses the
/// scene's root view controller instead.
final class NativeAppOpenAd: NSObject, FullScreenContentDelegate {
  static let shared = NativeAppOpenAd()

  weak var window: UIWindow?
  var muted = false
  private(set) var isReady = false

  private var ad: AppOpenAd?
  private var loading = false
  private var showing = false
  private var started = false
  private var allowShow = false
  private var lastBackground: Date?
  private var loadTime: Date?

  private let liveUnitId = "ca-app-pub-9297250663056879/5823343673"
  private let sampleUnitId = "ca-app-pub-3940256099942544/5575463023"

  private var unitId: String {
    #if DEBUG
    return sampleUnitId
    #else
    // TestFlight and Xcode-installed builds have a sandbox receipt.
    // Live units rarely fill before the app is on the App Store.
    let sandbox = Bundle.main.appStoreReceiptURL?.lastPathComponent == "sandboxReceipt"
    return sandbox ? sampleUnitId : liveUnitId
    #endif
  }

  func handleBecomeActive() {
    startIfNeeded()
    guard allowShow, !muted else { return }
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
      MobileAds.shared.start { _ in
        NSLog("[AppOpen] SDK started")
        self.load()
      }
    }
  }

  func enableAndShow() {
    NSLog("[AppOpen] enableAndShow muted=%d hasAd=%d loading=%d showing=%d",
          muted ? 1 : 0, ad != nil ? 1 : 0, loading ? 1 : 0, showing ? 1 : 0)
    allowShow = true
    startIfNeeded()
    if muted { return }
    show()
  }

  func load() {
    if muted || loading || ad != nil { return }
    loading = true
    isReady = false
    let id = unitId
    NSLog("[AppOpen] loading %@", id)
    AppOpenAd.load(withAdUnitID: id, request: Request()) { [weak self] ad, error in
      guard let self else { return }
      self.loading = false
      if let error {
        NSLog("[AppOpen] failed: %@", error.localizedDescription)
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { self.load() }
        return
      }
      self.ad = ad
      self.ad?.fullScreenContentDelegate = self
      self.loadTime = Date()
      self.isReady = true
      NSLog("[AppOpen] loaded")
      if self.allowShow && !self.muted {
        self.show()
      }
    }
  }

  func show() {
    if muted || showing { return }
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
      NSLog("[AppOpen] no view controller yet")
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { self.show() }
      return
    }
    showing = true
    NSLog("[AppOpen] presenting from %@", String(describing: type(of: presenter)))
    ad.present(from: presenter)
  }

  private func topViewController() -> UIViewController? {
    var controller = window?.rootViewController
    while let presented = controller?.presentedViewController {
      controller = presented
    }
    return controller
  }

  func adDidRecordImpression(_ ad: FullScreenPresentingAd) {
    NSLog("[AppOpen] showed")
  }

  func adDidDismissFullScreenContent(_ ad: FullScreenPresentingAd) {
    showing = false
    self.ad = nil
    isReady = false
    load()
  }

  func ad(
    _ ad: FullScreenPresentingAd,
    didFailToPresentFullScreenContentWithError error: Error
  ) {
    NSLog("[AppOpen] show failed: %@", error.localizedDescription)
    showing = false
    self.ad = nil
    isReady = false
    load()
  }
}
