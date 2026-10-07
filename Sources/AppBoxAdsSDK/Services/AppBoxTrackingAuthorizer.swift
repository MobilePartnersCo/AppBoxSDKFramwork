import Foundation
import UIKit
import AppTrackingTransparency

/// ATT(App Tracking Transparency) 권한 상태. `ATTrackingManager.AuthorizationStatus`를
/// 테스트에서 대체할 수 있도록 감쌌다.
enum AppBoxTrackingStatus: Equatable {
    case notDetermined
    case restricted
    case denied
    case authorized
    /// iOS 14 미만 — ATT가 없어 추적이 OS 권한으로 막히지 않는다.
    case unsupported
}

/// `AppBoxAdsSDK`가 facade로 돌려주는 실패. `AppBoxAdsSDK`는 `AppBoxSDK`를 import할 수 없어
/// (의존 방향이 반대) facade의 `AppBoxErrorCode` 대신 이 domain/code로 계약을 맞춘다.
let AppBoxAdsErrorDomain = "kr.co.mobpa.appbox.ads"

enum AppBoxAdsErrorCode: Int {
    /// Info.plist에 `NSUserTrackingUsageDescription`이 없다. 이 상태로 요청하면 앱이 죽는다.
    case missingTrackingUsageDescription = 1
}

/// ATT 시스템 팝업을 요청한다.
///
/// - 상태가 `.notDetermined`일 때만 요청하고, 이미 정해졌으면 팝업 없이 현재 상태를 돌려준다.
/// - 앱이 active가 아니면 iOS가 팝업을 띄우지 않고 넘어가므로, 다음 `didBecomeActive`에 요청한다.
///   푸시 권한 팝업이 닫힌 직후처럼 아직 active로 돌아오지 않은 순간을 위한 것이다.
/// - **결과는 콜백 값이 아니라 현재 권한 상태로 판단한다.** 다른 시스템 팝업 직후에 요청하면 iOS가 ATT 팝업을
///   띄워 둔 채 콜백을 먼저(실기에서는 `denied`로) 돌려준다. 이때 현재 상태는 아직 미결정이다.
///   이 경우 사용자가 응답할 때까지 기다린다. 응답해도 앱이 비활성→활성으로 바뀌지 않을 수 있어
///   `didBecomeActive`와 함께 짧은 간격으로 상태를 확인한다.
/// - 대기 중 활성화됐는데도 미결정이면(팝업이 끝내 뜨지 않음) 다시 요청한다. 요청은 최대 `maxRequestAttempts`회.
/// - 진행 중에 들어온 호출은 같은 결과로 함께 끝낸다. completion은 메인 스레드에서 호출마다 정확히 1회.
@MainActor
final class AppBoxTrackingAuthorizer {
    struct Environment {
        var status: () -> AppBoxTrackingStatus
        var requestAuthorization: (@escaping (AppBoxTrackingStatus) -> Void) -> Void
        var hasTrackingUsageDescription: () -> Bool
        var isApplicationActive: () -> Bool
        var observeDidBecomeActive: (@escaping () -> Void) -> NSObjectProtocol
        var removeObserver: (NSObjectProtocol) -> Void
        var scheduleAfter: (TimeInterval, @escaping () -> Void) -> Void
    }

    static let shared = AppBoxTrackingAuthorizer(environment: .live)
    /// 팝업이 끝내 뜨지 않는 경우에도 무한히 다시 요청하지 않도록 요청 횟수를 제한한다.
    static let maxRequestAttempts = 3
    /// 사용자 응답을 기다리는 동안 권한 상태를 확인하는 간격과 횟수(0.5초 × 240 = 2분).
    static let statusPollInterval: TimeInterval = 0.5
    static let maxStatusPolls = 240

    private let environment: Environment
    private var pendingCompletions: [(Bool, NSError?) -> Void] = []
    private var activeObserver: NSObjectProtocol?
    private var isRequesting = false
    private var requestAttempts = 0
    /// 대기 세대. 대기가 끝나거나 새로 시작되면 올려서 이전 상태 확인 예약을 무효로 만든다.
    private var waitGeneration = 0
    private var statusPolls = 0

    init(environment: Environment) {
        self.environment = environment
    }

    func request(completion: @escaping (Bool, NSError?) -> Void) {
        guard environment.hasTrackingUsageDescription() else {
            completion(false, NSError(
                domain: AppBoxAdsErrorDomain,
                code: AppBoxAdsErrorCode.missingTrackingUsageDescription.rawValue,
                userInfo: [NSLocalizedDescriptionKey: "NSUserTrackingUsageDescription is missing in Info.plist"]
            ))
            return
        }

        let current = environment.status()
        guard current == .notDetermined else {
            guard pendingCompletions.isEmpty || isRequesting else {
                // 대기 중이던 호출이 있으면(상태 확인 한도 이후 등) 이미 정해진 결과로 함께 끝낸다.
                pendingCompletions.append(completion)
                finish(with: current)
                return
            }
            completion(Self.isAuthorized(current), nil)
            return
        }

        let isInProgress = !pendingCompletions.isEmpty
        pendingCompletions.append(completion)
        // 이미 요청 중이거나 응답·활성화를 기다리는 중이면 그 결과를 함께 받는다.
        guard !isInProgress else { return }

        requestAttempts = 0
        if environment.isApplicationActive() {
            performRequest()
        } else {
            waitForActivation(pollStatus: false)
        }
    }

    private func performRequest() {
        isRequesting = true
        requestAttempts += 1
        environment.requestAuthorization { [weak self] _ in
            // ATTrackingManager는 임의의 큐에서 콜백한다. 콜백 값은 쓰지 않는다(타입 문서 참고).
            DispatchQueue.main.async {
                self?.handleRequestReturned()
            }
        }
    }

    private func handleRequestReturned() {
        isRequesting = false
        let current = environment.status()
        guard current == .notDetermined else {
            finish(with: current)
            return
        }
        // 팝업이 떠 있거나(응답 대기) 무시됐다. 응답 또는 다음 활성화를 기다린다.
        waitForActivation(pollStatus: true)
    }

    private func waitForActivation(pollStatus: Bool) {
        waitGeneration += 1
        if activeObserver == nil {
            activeObserver = environment.observeDidBecomeActive { [weak self] in
                Task { @MainActor in
                    self?.handleDidBecomeActive()
                }
            }
        }
        if pollStatus {
            statusPolls = 0
            scheduleStatusPoll(generation: waitGeneration)
        }
    }

    private func scheduleStatusPoll(generation: Int) {
        environment.scheduleAfter(Self.statusPollInterval) { [weak self] in
            Task { @MainActor in
                self?.handleStatusPoll(generation: generation)
            }
        }
    }

    private func handleStatusPoll(generation: Int) {
        guard generation == waitGeneration, !pendingCompletions.isEmpty, !isRequesting else { return }
        let current = environment.status()
        guard current == .notDetermined else {
            finish(with: current)
            return
        }
        statusPolls += 1
        if statusPolls < Self.maxStatusPolls {
            scheduleStatusPoll(generation: generation)
        }
        // 한도를 넘으면 상태 확인을 멈추고 다음 활성화만 기다린다.
    }

    private func handleDidBecomeActive() {
        guard !pendingCompletions.isEmpty, !isRequesting else { return }
        stopWaiting()

        let current = environment.status()
        guard current == .notDetermined else {
            finish(with: current)
            return
        }
        guard requestAttempts < Self.maxRequestAttempts else {
            finish(with: current)
            return
        }
        performRequest()
    }

    private func stopWaiting() {
        waitGeneration += 1
        if let observer = activeObserver {
            environment.removeObserver(observer)
            activeObserver = nil
        }
    }

    private func finish(with status: AppBoxTrackingStatus) {
        stopWaiting()
        let completions = pendingCompletions
        pendingCompletions.removeAll()
        let authorized = Self.isAuthorized(status)
        completions.forEach { $0(authorized, nil) }
    }

    private static func isAuthorized(_ status: AppBoxTrackingStatus) -> Bool {
        switch status {
        case .authorized, .unsupported:
            return true
        case .notDetermined, .restricted, .denied:
            return false
        }
    }
}

extension AppBoxTrackingAuthorizer.Environment {
    static var live: Self {
        Self(
            status: {
                guard #available(iOS 14, *) else { return .unsupported }
                return AppBoxTrackingStatus(ATTrackingManager.trackingAuthorizationStatus)
            },
            requestAuthorization: { completion in
                guard #available(iOS 14, *) else {
                    completion(.unsupported)
                    return
                }
                ATTrackingManager.requestTrackingAuthorization { status in
                    completion(AppBoxTrackingStatus(status))
                }
            },
            hasTrackingUsageDescription: {
                let value = Bundle.main.object(forInfoDictionaryKey: "NSUserTrackingUsageDescription") as? String
                return !(value?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            },
            isApplicationActive: {
                UIApplication.shared.applicationState == .active
            },
            observeDidBecomeActive: { handler in
                NotificationCenter.default.addObserver(
                    forName: UIApplication.didBecomeActiveNotification,
                    object: nil,
                    queue: .main
                ) { _ in handler() }
            },
            removeObserver: { NotificationCenter.default.removeObserver($0) },
            scheduleAfter: { delay, block in
                DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: block)
            }
        )
    }
}

@available(iOS 14, *)
private extension AppBoxTrackingStatus {
    init(_ status: ATTrackingManager.AuthorizationStatus) {
        switch status {
        case .notDetermined: self = .notDetermined
        case .restricted: self = .restricted
        case .denied: self = .denied
        case .authorized: self = .authorized
        @unknown default: self = .denied
        }
    }
}
