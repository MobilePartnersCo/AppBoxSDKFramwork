import Foundation
import AppBoxCoreSDK
import AppBoxLinkSDK

extension AppBoxDeepLink: AppBoxDeepLinkFacadeRuntimeProviding {
    public static var appBoxDeepLinkFacadeRuntime: AppBoxDeepLinkFacadeRuntime {
        AppBoxDeepLinkFacadeRuntimeAdapter.shared
    }
}

/// Core 계약을 링크 SDK 호출로 옮긴다. 링크 SDK의 `initialize`는 두 번째 호출을 무시하므로
/// 단독 SDK 등이 먼저 초기화했다면 그쪽 설정이 이긴다(오류 없음).
/// 유니버설 링크(`handleUserActivity`)는 이 계약에 없다.
final class AppBoxDeepLinkFacadeRuntimeAdapter: AppBoxDeepLinkFacadeRuntime {
    static let shared = AppBoxDeepLinkFacadeRuntimeAdapter()

    private let initializeLink: (AppBoxLinkConfig) -> Void
    private let handleLinkURL: (URL) -> Bool

    /// 시험에서 링크 SDK 호출을 가짜로 바꿀 수 있게 열어 둔다.
    init(
        initializeLink: @escaping (AppBoxLinkConfig) -> Void = { AppBoxLink.initialize($0) },
        handleLinkURL: @escaping (URL) -> Bool = { AppBoxLink.handleURL($0) }
    ) {
        self.initializeLink = initializeLink
        self.handleLinkURL = handleLinkURL
    }

    func initialize(
        projectId: String,
        linkHosts: [String],
        appScheme: String?,
        openableHosts: [String],
        deviceUserId: String?,
        firstScreenWait: TimeInterval,
        requestTimeout: TimeInterval
    ) {
        initializeLink(AppBoxLinkConfig(
            projectId: projectId,
            linkHosts: linkHosts,
            appScheme: appScheme,
            deviceUserId: deviceUserId,
            firstScreenWait: firstScreenWait,
            requestTimeout: requestTimeout,
            openableHosts: openableHosts
        ))
    }

    func handleURL(_ url: URL) -> Bool {
        handleLinkURL(url)
    }
}
