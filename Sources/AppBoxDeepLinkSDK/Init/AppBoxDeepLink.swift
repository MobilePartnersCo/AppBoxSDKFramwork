import Foundation
// 링크 SDK의 공개 API(`AppBoxLink.setDeepLinkListener` 등)를 이 모듈 하나만 import해도 쓸 수 있게 다시 내보낸다.
@_exported import AppBoxLinkSDK

/// AppBoxSDK가 `NSClassFromString("AppBoxDeepLink")`로 찾는 진입 클래스.
///
/// 이 product가 앱에 링크되어 있을 때만 존재한다. 실제 동작은 Core의
/// `AppBoxDeepLinkFacadeRuntime` 계약(`AppBoxDeepLinkFacadeRuntime.swift`)으로 노출한다.
/// 링크 결과는 `AppBoxLink.setDeepLinkListener`로 받는다.
@objc(AppBoxDeepLink)
public final class AppBoxDeepLink: NSObject {}
