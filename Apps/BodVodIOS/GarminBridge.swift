import BodVodCore
import BodVodUI
@preconcurrency import ConnectIQ
import Foundation

@MainActor
final class GarminBridge: NSObject, GarminTransport, IQAppMessageDelegate, IQDeviceEventDelegate, IQUIOverrideDelegate {
    // Matches Apps/BodVodGarmin/manifest.xml. There is no Connect IQ Store listing yet.
    private static let appID = UUID(uuidString: "43F0FD11-4D68-4AAC-AB05-EFF2A0BAE8D8")!
    private static let scheme = "bodvod-garmin"
    private static let deviceKey = "garmin.device.v1"
    private let model: AppModel
    private var link: GarminLink { model.garmin }
    private let sdk = ConnectIQ.sharedInstance()!
    private var app: IQApp?
    private var choosing = false
    private var confirmedPlanID: UUID?
    private var initialized = false

    init(model: AppModel) {
        self.model = model
        super.init()
        link.transport = self
        if let data = UserDefaults.standard.data(forKey: Self.deviceKey),
           let device = try? NSKeyedUnarchiver.unarchivedObject(ofClass: IQDevice.self, from: data) {
            initializeSDK()
            register(device)
        }
    }

    // Avoid requesting Bluetooth access on phones that never opt in.
    private func initializeSDK() {
        guard !initialized else { return }
        initialized = true
        sdk.initialize(withUrlScheme: Self.scheme, uiOverrideDelegate: self)
    }

    func chooseWatch() {
        initializeSDK()
        choosing = true
        link.status = "Select one watch in Garmin Connect."
        sdk.showDeviceSelection()
    }

    func open(_ url: URL) {
        guard choosing, url.scheme == Self.scheme else { return }
        choosing = false
        guard let devices = sdk.parseDeviceSelectionResponse(from: url) as? [IQDevice],
              devices.count == 1, let device = devices.first, device.uuid != nil,
              let data = try? NSKeyedArchiver.archivedData(withRootObject: device, requiringSecureCoding: true)
        else {
            link.status = "Select just one watch and try again."
            return
        }
        forgetWatch()
        UserDefaults.standard.set(data, forKey: Self.deviceKey)
        register(device)
    }

    private func register(_ device: IQDevice) {
        let target = IQApp(uuid: Self.appID, store: nil, device: device)!
        app = target
        link.watch = device.friendlyName ?? device.modelName ?? "Garmin"
        sdk.register(forDeviceEvents: device, delegate: self)
        sdk.register(forAppMessages: target, delegate: self)
        link.connected = sdk.getDeviceStatus(device) == .connected
    }

    func forgetWatch() {
        sdk.unregister(forAllAppMessages: self)
        sdk.unregister(forAllDeviceEvents: self)
        UserDefaults.standard.removeObject(forKey: Self.deviceKey)
        choosing = false
        app = nil
        link.watch = nil
        link.connected = false
        link.status = nil
    }

    func sendPlan(_ message: [Any]) {
        guard let app else { link.sending = false; return }
        let id = model.activeSession?.id
        confirmedPlanID = nil
        sdk.sendMessage(message, to: app, progress: nil) { [weak self] result in
            Task { @MainActor in
                guard let self else { return }
                self.link.sending = false
                guard self.model.activeSession?.id == id, self.confirmedPlanID != id else { return }
                self.link.status = result == .success
                    ? "Check the workout on your watch and press Start."
                    : "Couldn’t deliver the plan. Open BodVod on your watch and resend."
            }
        }
    }

    nonisolated func needsToInstallConnectMobile() {
        Task { @MainActor in
            choosing = false
            link.status = "Install Garmin Connect on this iPhone to choose a watch."
        }
    }

    nonisolated func deviceStatusChanged(_ device: IQDevice!, status: IQDeviceStatus) {
        let id = device?.uuid
        Task { @MainActor in
            guard id == app?.device.uuid else { return }
            link.connected = status == .connected
        }
    }

    private func acknowledge(_ result: GarminWorkout.Result, on target: IQApp) {
        sdk.sendMessage(result.acknowledgement, to: target, progress: nil) { _ in }
    }

    nonisolated func receivedMessage(_ message: Any!, from app: IQApp!) {
        guard let deviceID = app?.device?.uuid else { return }
        let result = try? GarminWorkout.Result(message as Any)
        let response = message as? [String]
        Task { @MainActor in
            guard let target = self.app, target.device.uuid == deviceID else { return }
            if let response, response.count == 2, response[1] == model.activeSession?.id.uuidString {
                confirmedPlanID = model.activeSession?.id
                if response[0] == "BV1.busy" {
                    link.status = "Another workout is on the watch. Sync or discard it first, then resend."
                } else if response[0] == "BV1.ready" {
                    link.status = "Ready on your watch."
                }
            }
            guard let result, await model.receiveGarmin(result), self.app === target else { return }
            acknowledge(result, on: target)
        }
    }
}
