import Foundation
import WebKit
import GoogleMobileAds

/// AppBox 웹뷰를 WebView API for Ads에 등록한다.
///
/// 프리로드 웹뷰가 메인 웹뷰로 재사용되거나 hook이 겹쳐 같은 웹뷰가 여러 번 들어와도
/// 한 번만 등록한다. 웹뷰는 약하게 보관해 수명을 늘리지 않는다.
@MainActor
final class AppBoxAdsWebViewRegistrar {
    static let shared = AppBoxAdsWebViewRegistrar(registerWithSDK: { MobileAds.shared.register($0) })

    private let registeredWebViews = NSHashTable<WKWebView>.weakObjects()
    private let registerWithSDK: (WKWebView) -> Void

    init(registerWithSDK: @escaping (WKWebView) -> Void) {
        self.registerWithSDK = registerWithSDK
    }

    func register(_ webView: WKWebView) {
        guard !registeredWebViews.contains(webView) else { return }
        registeredWebViews.add(webView)
        registerWithSDK(webView)
    }
}
