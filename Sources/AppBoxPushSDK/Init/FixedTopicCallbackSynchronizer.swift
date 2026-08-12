//
//  FixedTopicCallbackSynchronizer.swift
//  AppBoxPushSDK
//
//  고정 토픽은 서버 callback만으로 관리한다. 단말 FCM subscribe/unsubscribe와
//  topic filter는 이 계층의 책임이 아니다.
//

import Foundation

final class FixedTopicCallbackSynchronizer {
    struct Target: Equatable {
        let pushYn: String
        let topics: [String]
        let revision: UInt64
        let force: Bool

        var eventType: String { pushYn == "Y" ? "SUBSCRIBE" : "UNSUBSCRIBE" }

        func hasSameGoal(as other: Target) -> Bool {
            pushYn == other.pushYn && topics == other.topics
        }
    }

    typealias CallbackSender = (
        _ eventType: String,
        _ topic: String,
        _ completion: @escaping (Bool) -> Void
    ) -> Void

    private let lock = NSLock()
    private let callbackSender: CallbackSender
    private let loadSignature: () -> String?
    private let saveSignature: (String) -> Void
    private let signatureVersion = "v4"

    private var latestTarget: Target?
    private var inFlightTarget: Target?
    /// callback을 시작한 뒤에는 성공 응답으로 최신 목표가 확정될 때까지
    /// 저장된 signature를 현재 서버 상태의 근거로 사용하지 않는다.
    private var isStoredSignatureTrusted = true

    init(
        callbackSender: @escaping CallbackSender,
        loadSignature: @escaping () -> String?,
        saveSignature: @escaping (String) -> Void
    ) {
        self.callbackSender = callbackSender
        self.loadSignature = loadSignature
        self.saveSignature = saveSignature
    }

    func request(pushYn: String, topics: [String], revision: UInt64, force: Bool) {
        guard pushYn == "Y" || pushYn == "N" else { return }
        let normalizedTopics = Self.normalize(topics)
        guard !normalizedTopics.isEmpty else { return }

        let target = Target(
            pushYn: pushYn,
            topics: normalizedTopics,
            revision: revision,
            force: force
        )

        lock.lock()
        if let latestTarget, latestTarget.revision > revision {
            lock.unlock()
            return
        }
        latestTarget = target
        guard inFlightTarget == nil else {
            lock.unlock()
            return
        }
        let next = takeNextTargetUnlocked()
        lock.unlock()

        if let next {
            send(next)
        }
    }

    func signature(pushYn: String, topics: [String]) -> String {
        let normalizedTopics = Self.normalize(topics)
        return "\(signatureVersion)|mode=callback-only|pushYn=\(pushYn)|topics=\(normalizedTopics.joined(separator: ","))"
    }

    private func send(_ target: Target) {
        sendTopic(at: 0, target: target)
    }

    private func sendTopic(at index: Int, target: Target) {
        guard index < target.topics.count else {
            finish(target: target, success: true)
            return
        }

        callbackSender(target.eventType, target.topics[index]) { [weak self] success in
            guard let self else { return }
            guard success else {
                self.finish(target: target, success: false)
                return
            }
            self.sendTopic(at: index + 1, target: target)
        }
    }

    private func finish(target: Target, success: Bool) {
        var next: Target?

        lock.lock()
        if success,
           let latestTarget,
           target.hasSameGoal(as: latestTarget),
           !latestTarget.force || target.force {
            saveSignature(signature(pushYn: latestTarget.pushYn, topics: latestTarget.topics))
            isStoredSignatureTrusted = true
            inFlightTarget = nil
        } else {
            inFlightTarget = nil
            next = takeNextTargetUnlocked(after: target.revision)
        }
        lock.unlock()

        if let next {
            send(next)
        }
    }

    /// 최신 요청만 꺼낸다. callback 실패는 같은 세션에서 즉시 반복하지 않는다.
    private func takeNextTargetUnlocked(after completedRevision: UInt64? = nil) -> Target? {
        guard let latestTarget else { return nil }
        if let completedRevision, latestTarget.revision <= completedRevision {
            return nil
        }

        let currentSignature = signature(pushYn: latestTarget.pushYn, topics: latestTarget.topics)
        guard latestTarget.force || !isStoredSignatureTrusted || loadSignature() != currentSignature else {
            return nil
        }
        // 요청 결과가 실패하거나 최신 목표보다 오래된 성공일 수 있으므로, 최신 callback이
        // 성공해 signature를 다시 기록하기 전까지 기존 signature는 신뢰하지 않는다.
        isStoredSignatureTrusted = false
        inFlightTarget = latestTarget
        return latestTarget
    }

    private static func normalize(_ topics: [String]) -> [String] {
        Array(Set(topics.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }))
            .filter { !$0.isEmpty }
            .sorted()
    }
}
