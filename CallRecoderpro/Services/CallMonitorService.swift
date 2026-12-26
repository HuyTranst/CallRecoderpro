import Foundation
import CallKit
import AVFoundation

/// Theo dõi trạng thái cuộc gọi qua CallKit & AudioSession để tự động ghi âm khi bật chế độ TrollStore Auto-Record.
@MainActor
final class CallMonitorService: NSObject, ObservableObject {
    static let shared = CallMonitorService()

    @Published var isAutoRecordEnabled: Bool {
        didSet { UserDefaults.standard.set(isAutoRecordEnabled, forKey: "autoRecordCalls") }
    }
    @Published private(set) var activeCallCount: Int = 0
    @Published private(set) var isCallActive: Bool = false

    private var callObserver: CXCallObserver?
    private let observerQueue = DispatchQueue(label: "com.huytranst.callrecoderpro.callobserver")

    private override init() {
        self.isAutoRecordEnabled = UserDefaults.standard.object(forKey: "autoRecordCalls") as? Bool ?? true
        super.init()
        let observer = CXCallObserver()
        observer.setDelegate(self, queue: observerQueue)
        self.callObserver = observer
    }
}

extension CallMonitorService: CXCallObserverDelegate {
    nonisolated func callObserver(_ callObserver: CXCallObserver, callChanged call: CXCall) {
        let activeCalls = callObserver.calls.filter { !$0.hasEnded }
        let isConnected = call.hasConnected && !call.hasEnded
        let direction: CallDirection = call.isOutgoing ? .outgoing : .incoming

        Task { @MainActor in
            self.activeCallCount = activeCalls.count
            self.isCallActive = !activeCalls.isEmpty

            guard self.isAutoRecordEnabled else { return }

            if isConnected && !AudioRecorderService.shared.isRecording {
                AudioRecorderService.shared.startRecording(
                    source: .phone,
                    direction: direction,
                    phoneNumber: nil,
                    contactName: nil
                )
            } else if activeCalls.isEmpty && AudioRecorderService.shared.isRecording {
                AudioRecorderService.shared.stopRecording()
            }
        }
    }
}
