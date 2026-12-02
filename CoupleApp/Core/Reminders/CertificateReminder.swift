import Foundation
import UserNotifications

/// Сертификат бесплатного аккаунта Apple живёт 7 дней, потом приложение не запускается.
/// Напоминание приходит на ВСЕ устройства (Платоня, Настя, Mac): первое через 6 дней 14 часов
/// после установки (за ~10 часов до конца 7 дней), дальше каждые 3 часа до переустановки.
/// Дата установки = первый запуск новой сборки: новая установка меняет файл программы.
enum CertificateReminder {
    private static let idPrefix = "app.certificate.reminder."
    private static let installedKey = "cert.installedAt"
    private static let signatureKey = "cert.buildSignature"
    /// Через сколько после установки первое напоминание: 6 дней 14 часов (за ~10 часов до конца 7 дней).
    private static let firstOffset: TimeInterval = (6 * 24 + 14) * 3_600
    /// Повторы каждые 3 часа до переустановки (до конца срока).
    private static let repeats = 4
    private static let repeatStep: TimeInterval = 3 * 3_600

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

    /// Вызывать при каждом открытии приложения (у всех аккаунтов).
    @MainActor
    static func refresh() {
        let defaults = UserDefaults.standard
        let current = signature
        var installed = defaults.double(forKey: installedKey)
        let isNewInstall = installed == 0 || defaults.string(forKey: signatureKey) != current
        if isNewInstall {
            installed = Date.now.timeIntervalSince1970
            defaults.set(installed, forKey: installedKey)
            defaults.set(current, forKey: signatureKey)
        }
        let base = Date(timeIntervalSince1970: installed)
        var plans: [(String, Date, String, String)] = []
        for day in 0..<repeats {
            let fire = base.addingTimeInterval(firstOffset + Double(day) * repeatStep)
            guard fire > .now else { continue }
            plans.append(("\(idPrefix)\(day)", fire, "Пора обновить сертификат",
                          "Приложение перестанет работать примерно через 10 часов. Платоне нужно обновить сертификат."))
        }
        let center = UNUserNotificationCenter.current()
        Task {
            let pending = await center.pendingNotificationRequests()
            // Старое тестовое уведомление больше не нужно.
            center.removePendingNotificationRequests(withIdentifiers: pending.map(\.identifier).filter { $0.hasPrefix(idPrefix) || $0 == "app.certificate.test" })
            guard !plans.isEmpty else { return }
            let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
            guard granted else { return }
            for (id, fire, title, body) in plans {
                let content = UNMutableNotificationContent()
                content.title = title
                content.body = body
                content.sound = .default
                let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
                let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
                try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
            }
        }
    }
}
