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
  private var usingSample = false
  private var lastBackground: Date?
  private var loadTime: Date?

  private let liveUnitId = "ca-app-pub-9297250663056879/5823343673"
  private let sampleUnitId = "ca-app-pub-3940256099942544/5577556313"

  private var unitId: String {
    #if DEBUG
    return sampleUnitId
    #else
    return usingSample ? sampleUnitId : liveUnitId
    #endif
  }

  func handleBecomeActive() {
    startIfNeeded()
    guard allowShow, !muted else { return }
    if let lastBackground, Date().timeIntervalSince(lastBackground) >= 2 {
      show()
    }
  }

  func handleBackground() {
    lastBackground = Date()
  }

  func startIfNeeded() {
    guard !started else { return }
    started = true
    AdsTracking.request { _ in
      MobileAds.shared.start { _ in
        self.load()
      }
    }
  }

  func enableAndShow() {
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
    NSLog("Native app open loading %@", id)
    AppOpenAd.load(withAdUnitID: id, request: Request()) { [weak self] ad, error in
      guard let self else { return }
      self.loading = false
      if let error {
        NSLog("Native app open failed: %@", error.localizedDescription)
        #if !DEBUG
        if !self.usingSample {
          self.usingSample = true
          DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self.load() }
          return
        }
        #endif
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { self.load() }
        return
      }
      self.ad = ad
      self.ad?.fullScreenContentDelegate = self
      self.loadTime = Date()
      self.isReady = true
      NSLog("Native app open loaded")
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
      NSLog("Native app open: no view controller yet")
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { self.show() }
      return
    }
    showing = true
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
    NSLog("Native app open showed")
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
    NSLog("Native app open show failed: %@", error.localizedDescription)
    showing = false
    self.ad = nil
    isReady = false
    load()
  }
}
