import Foundation

public func hotbarText(_ key: String, _ values: String...) -> String {
    let text = Bundle.main.localizedString(forKey: key, value: key, table: nil)
    return values.isEmpty ? text : String(format: text, arguments: values)
}
