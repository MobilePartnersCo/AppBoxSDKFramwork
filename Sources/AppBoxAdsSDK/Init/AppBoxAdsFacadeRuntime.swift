import Foundation
import WebKit
import AppBoxCoreSDK

extension AppBoxAds: AppBoxAdsFacadeRuntimeProviding {
    public static var appBoxAdsFacadeRuntime: AppBoxAdsFacadeRuntime {
        AppBoxAdsFacadeRuntimeAdapter.shared
    }
}

private final class AppBoxAdsFacadeRuntimeAdapter: AppBoxAdsFacadeRuntime {
    static let shared = AppBoxAdsFacadeRuntimeAdapter()

    private init() {}

    @MainActor
    func registerWebView(_ webView: AnyObject) {
        guard let webView = webView as? WKWebView else { return }
        AppBoxAdsWebViewRegistrar.shared.register(webView)
    }

    @MainActor
    func requestTrackingAuthorization(completion: @escaping (Bool, NSError?) -> Void) {
        AppBoxTrackingAuthorizer.shared.request(completion: completion)
    }
}
