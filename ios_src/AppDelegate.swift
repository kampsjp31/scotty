import Flutter
import UIKit
import CryptoKit
import Security

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
    private var channels: [FlutterMethodChannel] = []

    func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
        GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
        let messenger = engineBridge.applicationRegistrar.messenger()
        let display = FlutterMethodChannel(name: "scotty/display", binaryMessenger: messenger)
        display.setMethodCallHandler { call, result in
            guard call.method == "keepAwake" else { result(FlutterMethodNotImplemented); return }
            UIApplication.shared.isIdleTimerDisabled = (call.arguments as? Bool) == true
            result(nil)
        }
        let local = FlutterMethodChannel(name: "scotty/local_network", binaryMessenger: messenger)
        local.setMethodCallHandler { call, result in
            // The system requests local network access on the first socket operation.
            if call.method == "request" { result(true) } else { result(FlutterMethodNotImplemented) }
        }
        let storage = FlutterMethodChannel(name: "scotty/storage", binaryMessenger: messenger)
        storage.setMethodCallHandler { call, result in
            guard call.method == "excludeOfflineBackup" else { result(FlutterMethodNotImplemented); return }
            do {
                var url = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true).appendingPathComponent("scotty-offline", isDirectory: true)
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                try url.setResourceValues(values)
                result(nil)
            } catch { result(FlutterError(code: "storage", message: error.localizedDescription, details: nil)) }
        }
        let radio = FlutterMethodChannel(name: "scotty/bluetooth", binaryMessenger: messenger)
        radio.setMethodCallHandler { [weak self] call, result in
            guard let self = self else { result(FlutterError(code: "unavailable", message: "Native bridge unavailable", details: nil)); return }
            self.handleRadio(call, result: result)
        }
        channels = [display, local, storage, radio]
    }

    private enum KeyError: Error { case invalidInput, keyUnavailable }

    // A device-only Keychain item. Never return private key material to Flutter.
    private func privateKey(_ account: String) throws -> P256.Signing.PrivateKey {
        guard UUID(uuidString: account) != nil else { throw KeyError.invalidInput }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.scottyapp.scotty.signing",
            kSecAttrAccount as String: account.lowercased()
        ]
        var lookup = query
        lookup[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(lookup as CFDictionary, &item)
        if status == errSecSuccess, let data = item as? Data {
            return try P256.Signing.PrivateKey(rawRepresentation: data)
        }
        guard status == errSecItemNotFound else { throw KeyError.keyUnavailable }
        let key = P256.Signing.PrivateKey()
        var entry = query
        entry[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        entry[kSecValueData as String] = key.rawRepresentation
        guard SecItemAdd(entry as CFDictionary, nil) == errSecSuccess else { throw KeyError.keyUnavailable }
        return key
    }

    private func handleRadio(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        do {
            switch call.method {
            case "permission":
                result(false)
            case "scan", "broadcast":
                result(FlutterError(code: "unsupported", message: "Bluetooth broadcast is not available on iOS in this pilot. Use internet or local Wi-Fi.", details: nil))
            case "stopScan", "stopBroadcast":
                result(nil)
            case "publicKey":
                guard let account = call.arguments as? String else { throw KeyError.invalidInput }
                result(try privateKey(account).publicKey.derRepresentation.base64EncodedString())
            case "sign":
                guard let args = call.arguments as? [String: Any], let account = args["account"] as? String,
                      let message = args["message"] as? FlutterStandardTypedData else { throw KeyError.invalidInput }
                let signature = try privateKey(account).signature(for: message.data)
                result(FlutterStandardTypedData(bytes: signature.derRepresentation))
            case "verify":
                guard let args = call.arguments as? [String: Any], let encoded = args["key"] as? String,
                      let der = Data(base64Encoded: encoded), let message = args["message"] as? FlutterStandardTypedData,
                      let signature = args["signature"] as? FlutterStandardTypedData else { result(false); return }
                do {
                    let key = try P256.Signing.PublicKey(derRepresentation: der)
                    let sig = try P256.Signing.ECDSASignature(derRepresentation: signature.data)
                    result(key.isValidSignature(sig, for: message.data))
                } catch { result(false) }
            default:
                result(FlutterMethodNotImplemented)
            }
        } catch { result(FlutterError(code: "device_key", message: "Scotty could not access the local signing key.", details: nil)) }
    }
}
