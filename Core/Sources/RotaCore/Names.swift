import Foundation

let dayNames = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]

/// "7.5 h" or "7,5 Std."
func hoursText(_ minutes: Int) -> String {
    var text = String(format: "%.2f", Double(minutes) / 60)
    while text.hasSuffix("0") { text.removeLast() }
    if text.hasSuffix(".") { text.removeLast() }
    return tr("{} h", Language.current == .german ? text.replacingOccurrences(of: ".", with: ",") : text)
}

private let exampleTasks = ["Open up", "Count float", "Deliveries", "Restock", "Cash up", "Lock up"]

/// The example tasks the app starts with follow the language, like the two starting shifts.
/// Any other name stays as it was typed.
func taskName(_ stored: String) -> String {
    guard let english = exampleTasks.first(where: { $0 == stored || german[$0] == stored }) else { return stored }
    return Language.current == .german ? german[english] ?? english : english
}
