import Foundation

/// The Mac App Store edition is built from the same code with STORE set (scripts/appstore.sh). What Apple's rules don't allow there is left out:
/// checking for updates and the donate link (the store does both its own way), and showing key presses, which needs Input Monitoring.
/// The checks are left out of it too, unless CHECKS is set, which is how the store edition itself is checked.
enum Store {
    #if STORE
    static let edition = true
    #else
    static let edition = false
    #endif
    /// The app's number in the store, once App Store Connect has given it one: it makes the link people share.
    static let page: URL? = (Bundle.main.object(forInfoDictionaryKey: "KSAppStoreID") as? String).flatMap(page(id:))
    static func page(id: String) -> URL? {
        !id.isEmpty && id.count < 16 && id.allSatisfy { $0.isASCII && $0.isNumber } ? URL(string: "https://apps.apple.com/app/id\(id)") : nil
    }
    static let privacy = URL(string: "https://koolshot.app/privacy")!
    static let support = URL(string: "https://koolshot.app/support")!
}
