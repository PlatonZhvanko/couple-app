import Foundation
import UserNotifications

/// Сертификат бесплатного аккаунта Apple живёт 7 дней, потом приложение не запускается.
/// Напоминание приходит на ВСЕ устройства (Платоня, Настя, Mac): первое через 5 дней 22 часа
/// после установки (срок считаем 6 дней 10 часов, минус 12 часов), дальше раз в день до переустановки.
/// Дата установки = первый запуск новой сборки: новая установка меняет файл программы.
enum CertificateReminder {
    private static let idPrefix = "app.certificate.reminder."
    private static let testID = "app.certificate.test"
    private static let installedKey = "cert.installedAt"
    private static let signatureKey = "cert.buildSignature"
    private static let testDoneKey = "cert.testSentFor"
    /// Через сколько после установки первое напоминание: 5 дней 22 часа.
    private static let firstOffset: TimeInterval = (5 * 24 + 22) * 3_600
    /// Повторы раз в сутки.
    private static let repeats = 3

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
            let fire = base.addingTimeInterval(firstOffset + Double(day) * 86_400)
            guard fire > .now else { continue }
            plans.append(("\(idPrefix)\(day)", fire, "Пора обновить приложение",
                          "Сертификат «Вдвоём» скоро истечёт. Переустанови приложение из Xcode, пока оно не перестало открываться."))
        }
        // Одноразовое тестовое уведомление через минуту после первого запуска этой сборки.
        let needsTest = defaults.string(forKey: testDoneKey) != current
        if needsTest {
            defaults.set(current, forKey: testDoneKey)
            plans.append((testID, .now.addingTimeInterval(60), "Проверка уведомлений",
                          "Это тест: напоминание об обновлении сертификата будет приходить так же."))
        }
        let center = UNUserNotificationCenter.current()
        Task {
            let pending = await center.pendingNotificationRequests()
            center.removePendingNotificationRequests(withIdentifiers: pending.map(\.identifier).filter { $0.hasPrefix(idPrefix) })
            guard !plans.isEmpty else { return }
            let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
            guard granted else { return }
            for (id, fire, title, body) in plans {
                let content = UNMutableNotificationContent()
                content.title = title
                content.body = body
                content.sound = .default
                let trigger: UNNotificationTrigger
                if id == testID {
                    trigger = UNTimeIntervalNotificationTrigger(timeInterval: 60, repeats: false)
                } else {
                    let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
                    trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
                }
                try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
            }
        }
    }
}
