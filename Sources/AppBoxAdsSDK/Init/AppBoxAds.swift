import Foundation

/// AppBoxSDK가 `NSClassFromString("AppBoxAds")`로 찾는 진입 클래스.
///
/// 이 product가 앱에 링크되어 있을 때만 존재한다. 실제 동작은 Core의
/// `AppBoxAdsFacadeRuntime` 계약(`AppBoxAdsFacadeRuntime.swift`)으로 노출한다.
@objc(AppBoxAds)
public final class AppBoxAds: NSObject {}
