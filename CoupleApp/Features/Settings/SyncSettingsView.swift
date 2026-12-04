import SwiftUI

/// Состояние синхронизации между телефонами.
/// Как настроить сервер: docs/sync-setup.md в репозитории.
struct SyncSettingsView: View {
    @Environment(AccountStore.self) private var account
    @Environment(SyncCoordinator.self) private var sync
    @State private var isWorking = false
    @State private var pingResult: String? = nil

    var body: some View {
        Form {
            Section {
                LabeledContent("Статус", value: sync.status.title)
                if case let .failed(message) = sync.status {
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
                if let last = sync.lastSyncedAt {
                    LabeledContent("Последний раз", value: last.formatted(date: .abbreviated, time: .shortened))
                }
                if account.isServerMode {
                    Button("Синхронизировать сейчас") {
                        isWorking = true
                        Task {
                            await sync.syncNow()
                            isWorking = false
                        }
                    }
                    .disabled(isWorking)
                    Button("Перечитать всё с сервера") {
                        isWorking = true
                        Task {
                            await sync.resyncEverything()
                            isWorking = false
                        }
                    }
                    .disabled(isWorking)
                }
            } footer: {
                if !account.isServerMode {
                    Text("Вы вошли без сервера, поэтому данные хранятся только на этом телефоне. Чтобы включить синхронизацию, выйдите из аккаунта и войдите по почте и паролю.")
                }
            }

            if account.isServerMode {
                Section("Сервер") {
                    LabeledContent("Адрес", value: account.config.url)
                }
            }

            Section("Диагностика") {
                LabeledContent("Вход", value: account.isSignedIn ? (account.isServerMode ? "через сервер" : "без сервера (данные только здесь)") : "не выполнен")
                LabeledContent("Профиль", value: account.me.map { $0.rawValue } ?? "—")
                LabeledContent("Почта", value: account.email ?? "—")
                LabeledContent("Адрес сервера", value: account.config.url.isEmpty ? "не задан" : account.config.url)
                LabeledContent("Ключ", value: account.config.anonKey.isEmpty ? "не задан" : "задан (\(account.config.anonKey.count) симв.)")
                LabeledContent("Токен входа", value: account.client?.session == nil ? "нет" : "есть")
                if let expires = account.client?.session?.expiresAt {
                    LabeledContent("Токен до", value: expires.formatted(date: .abbreviated, time: .standard))
                }
                LabeledContent("Токен в Keychain", value: KeychainStore.data(for: "account.supabaseSession") == nil ? "нет" : "есть")
                LabeledContent("Успешный запрос", value: sync.lastSuccessAt.map { $0.formatted(date: .abbreviated, time: .standard) } ?? "ещё не было")
                if let error = sync.lastError {
                    Text("Последняя ошибка: \(error)").font(.footnote).foregroundStyle(.red)
                }
                Button("Проверить связь с сервером") {
                    Task { pingResult = await ping() }
                }
                if let pingResult {
                    Text(pingResult).font(.footnote).textSelection(.enabled)
                }
            }
        }
        .navigationTitle("Синхронизация")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// Живой запрос к серверу: показывает, доходит ли приложение до Supabase и принимает ли он вход.
    private func ping() async -> String {
        guard let client = account.client else { return "Клиент не создан: нет адреса или ключа." }
        guard client.session != nil else { return "Нет токена входа: выйдите из аккаунта и войдите заново." }
        do {
            let data = try await client.rest("records", query: "select=id&limit=1")
            return "Сервер ответил, вход принят (\(data.count) байт)."
        } catch {
            return "Не удалось: \(error.localizedDescription)"
        }
    }
}
