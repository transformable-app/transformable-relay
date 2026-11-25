import React
import ReplayKit
import GoogleCast

@objc(RelayBridge)
final class RelayBridge: NSObject {
    @objc static func requiresMainQueueSetup() -> Bool { true }
    @objc func getSnapshot(_ resolve: @escaping RCTPromiseResolveBlock, rejecter reject: @escaping RCTPromiseRejectBlock) {
        DispatchQueue.main.async { resolve(RelayController.shared.snapshot()) }
    }
    @objc func start(_ resolve: @escaping RCTPromiseResolveBlock, rejecter reject: @escaping RCTPromiseRejectBlock) {
        perform(resolve, reject) {
            // Keep the actual system picker mounted in the main button. UIKit
            // activation opens only Apple's required approval sheet.
            guard let picker = RelayBroadcastPickerManager.currentPicker, picker.window != nil,
                  let button = picker.subviews.compactMap({ $0 as? UIButton }).first else {
                throw NSError(domain: "Relay", code: 1, userInfo: [NSLocalizedDescriptionKey:
                    "The screen-sharing button is unavailable. Return to Relay and try again."])
            }
            try RelayController.shared.prepare()
            button.sendActions(for: .touchUpInside)
        }
    }
    @objc func stop(_ resolve: @escaping RCTPromiseResolveBlock, rejecter reject: @escaping RCTPromiseRejectBlock) {
        perform(resolve, reject) { try RelayController.shared.stop() }
    }
    @objc func setLowMemoryMode(_ enabled: Bool, resolver resolve: @escaping RCTPromiseResolveBlock,
                                rejecter reject: @escaping RCTPromiseRejectBlock) {
        perform(resolve, reject) { try RelayController.shared.setLowMemoryMode(enabled) }
    }
    @objc func reload(_ resolve: @escaping RCTPromiseResolveBlock, rejecter reject: @escaping RCTPromiseRejectBlock) {
        perform(resolve, reject) { try RelayController.shared.reload() }
    }
    @objc func catchUp(_ resolve: @escaping RCTPromiseResolveBlock, rejecter reject: @escaping RCTPromiseRejectBlock) {
        perform(resolve, reject) { try RelayController.shared.catchUp() }
    }
    private func perform(_ resolve: @escaping RCTPromiseResolveBlock, _ reject: @escaping RCTPromiseRejectBlock,
                         action: @escaping () throws -> Void) {
        DispatchQueue.main.async {
            do { try action(); resolve(nil) }
            catch { reject("relay_error", error.localizedDescription, error) }
        }
    }
}

@objc(RelayCastButtonManager)
final class RelayCastButtonManager: RCTViewManager {
    override static func requiresMainQueueSetup() -> Bool { true }
    override func view() -> UIView! {
        let button = GCKUICastButton(frame: CGRect(x: 0, y: 0, width: 56, height: 56))
        button.tintColor = UIColor(red: 0.83, green: 0.97, blue: 0.42, alpha: 1)
        button.accessibilityLabel = "Connect to a TV"
        return button
    }
}

@objc(RelayBroadcastPickerManager)
final class RelayBroadcastPickerManager: RCTViewManager {
    static weak var currentPicker: RPSystemBroadcastPickerView?
    override static func requiresMainQueueSetup() -> Bool { true }
    override func view() -> UIView! {
        let picker = RPSystemBroadcastPickerView(frame: CGRect(x: 0, y: 0, width: 56, height: 56))
        picker.preferredExtension = Bundle.main.object(forInfoDictionaryKey: "RelayBroadcastExtension") as? String
        picker.showsMicrophoneButton = false
        picker.accessibilityLabel = "Start screen broadcast"
        picker.tintColor = UIColor(red: 0.07, green: 0.09, blue: 0.07, alpha: 1)
        Self.currentPicker = picker
        return picker
    }
}
