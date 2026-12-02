import Foundation
import UserNotifications

/// Сертификат бесплатного аккаунта Apple живёт 7 дней, потом приложение не запускается.
/// За 12 часов до конца напоминаем (локальное уведомление) переустановить сборку.
/// Дата установки = первый запуск новой сборки: новая установка меняет файл программы.
enum CertificateReminder {
    private static let id = "app.certificate.reminder"
    private static let installedKey = "cert.installedAt"
    private static let signatureKey = "cert.buildSignature"
    private static let validDays = 7
    private static let hoursBefore = 12

    /// Отпечаток установленной сборки: меняется при каждой новой установке из Xcode.
    private static var signature: String {
        let info = Bundle.main.infoDictionary
        let build = (info?["CFBundleVersion"] as? String) ?? ""
        var stamp = 0
        if let url = Bundle.main.executableURL,
           let attrs = try? FileManager.default.attributesOfItem(atPath: url.path) {
            let date = (attrs[.modificationDate] as? Date) ?? (attrs[.creationDate] as? Date)
            stamp = Int(date?.timeIntervalSince1970 ?? 0)
        }
        return "\(build)|\(stamp)"
    }

    /// Вызывать при каждом открытии. `enabled` — только телефон Платони.
    @MainActor
    static func refresh(enabled: Bool) {
        let center = UNUserNotificationCenter.current()
        guard enabled else {
            center.removePendingNotificationRequests(withIdentifiers: [id])
            return
        }
        #if targetEnvironment(macCatalyst)
        center.removePendingNotificationRequests(withIdentifiers: [id])
        return
        #else
        let defaults = UserDefaults.standard
        let current = signature
        var installed = defaults.double(forKey: installedKey)
        if installed == 0 || defaults.string(forKey: signatureKey) != current {
            installed = Date.now.timeIntervalSince1970
            defaults.set(installed, forKey: installedKey)
            defaults.set(current, forKey: signatureKey)
        }
        let expires = Date(timeIntervalSince1970: installed).addingTimeInterval(Double(validDays) * 86_400)
        let fire = expires.addingTimeInterval(-Double(hoursBefore) * 3_600)
        guard fire > .now else {
            center.removePendingNotificationRequests(withIdentifiers: [id])
            return
        }
        Task {
            center.removePendingNotificationRequests(withIdentifiers: [id])
            let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = "Пора обновить приложение"
            content.body = "Сертификат «Вдвоём» истекает примерно через 12 часов. Переустанови приложение из Xcode, пока оно не перестало открываться."
            content.sound = .default
            let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
            try? await center.add(UNNotificationRequest(
                identifier: id, content: content,
                trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)))
        }
        #endif
    }
}
