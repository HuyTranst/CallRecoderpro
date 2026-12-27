import Foundation
import CallKit
import AVFoundation

/// Theo dõi trạng thái cuộc gọi qua CallKit & TelephonyUtilities (TUCallCenter) để lấy số ĐT, nguồn Zalo/Phone và tự động ghi âm.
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
        observer.setDelegate(self, queue: .main)
        self.callObserver = observer
    }

    private func detectCallSource(bundleId: String?) -> CallSource {
        guard let bid = bundleId?.lowercased() else { return .phone }
        if bid.contains("zalo") || bid.contains("zingalo") { return .zalo }
        if bid.contains("facetime") { return .facetime }
        if bid.contains("messenger") || bid.contains("orca") { return .messenger }
        if bid.contains("telephony") || bid.contains("mobilephone") || bid.contains("in-call") { return .phone }
        return .other
    }
}

extension CallMonitorService: CXCallObserverDelegate {
    nonisolated func callObserver(_ callObserver: CXCallObserver, callChanged call: CXCall) {
        let activeCalls = callObserver.calls.filter { !$0.hasEnded }
        let isConnected = call.hasConnected && !call.hasEnded
        let fallbackDirection: CallDirection = call.isOutgoing ? .outgoing : .incoming

        Task { @MainActor in
            // TUCallCenter bắt buộc phải gọi trên Main Queue (dispatch_assert_queue)
            let tuInfo = TelephonyCallHelper.currentActiveCall()
            self.activeCallCount = activeCalls.count
            self.isCallActive = !activeCalls.isEmpty

            guard self.isAutoRecordEnabled else { return }

            // Nếu daemon call-monitor gốc đang chạy, để call-monitor + call-recorder ghi âm cuộc gọi chuẩn,
            // còn app chỉ đồng bộ file từ /var/mobile/Media/TrollRecorder vào thư mục MM-yyyy khi kết thúc.
            let daemonRunning = DaemonLauncher.ensureCallMonitorRunning()
            if daemonRunning {
                if activeCalls.isEmpty {
                    RecordingStorageManager.shared.syncFromTrollRecorderDirectory()
                }
                return
            }

            if isConnected && !AudioRecorderService.shared.isRecording {
                let phone = tuInfo?.phoneNumber
                let source = self.detectCallSource(bundleId: tuInfo?.providerBundleId)
                let direction: CallDirection = (tuInfo?.isOutgoing ?? (fallbackDirection == .outgoing)) ? .outgoing : .incoming
                AudioRecorderService.shared.startRecording(
                    source: source,
                    direction: direction,
                    phoneNumber: phone,
                    contactName: nil
                )
            } else if activeCalls.isEmpty && AudioRecorderService.shared.isRecording {
                AudioRecorderService.shared.stopRecording()
            }
        }
    }
}
