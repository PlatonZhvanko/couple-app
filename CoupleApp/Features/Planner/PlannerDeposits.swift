import SwiftData
import SwiftUI

// MARK: - Модель

/// Пополнение депозита клиента: клиент принёс деньги «про запас».
/// Баланс = все пополнения минус оплаты визитов способом «Депозит».
/// Списание ручное: оплата занятия депозитом это обычная отметка оплаты в записи.
@Model
final class PlannerDeposit: SyncableModel {
    struct Payload: Codable {
        var clientID: UUID
        var amount: Double
        /// Как пополнили: "cash" или "transfer".
        var method: String
        var at: Date
    }

    static let recordKind = "planner.deposit"

    var syncID: UUID = UUID()
    var clientID: UUID = UUID()
    var amount: Double = 0
    var method: String = PlannerPayMethod.cash.rawValue
    /// Когда пополнили (деньги в статистике считаются в этот день).
    var at: Date = Date.now
    var updatedAt: Date = Date.now
    var deletedAt: Date? = nil
    var needsSync: Bool = true

    init(clientID: UUID, amount: Double, method: PlannerPayMethod, at: Date = .now) {
        self.syncID = UUID()
        self.clientID = clientID
        self.amount = amount
        self.method = method.rawValue
        self.at = at
    }

    init(syncID: UUID, payload: Payload) {
        self.syncID = syncID
        apply(payload)
    }

    var payload: Payload { Payload(clientID: clientID, amount: amount, method: method, at: at) }

    func apply(_ payload: Payload) {
        clientID = payload.clientID
        amount = payload.amount
        method = payload.method
        at = payload.at
    }

    var methodValue: PlannerPayMethod { PlannerPayMethod(rawValue: method) ?? .cash }

    /// «Наличные» или «Перевод».
    var methodTitle: String { methodValue == .transfer ? "Перевод" : "Наличные" }
}

// MARK: - Операции

@MainActor
enum PlannerDepositStore {
    /// Живые пополнения.
    static func topUps(_ context: ModelContext) -> [PlannerDeposit] {
        ((try? context.fetch(FetchDescriptor<PlannerDeposit>())) ?? []).filter { $0.deletedAt == nil }
    }

    /// Оплаты визитов депозитом, у которых запись ещё есть в журнале.
    static func liveSpends(_ context: ModelContext, clientID: UUID? = nil) -> [(payment: PlannerPayment, title: String)] {
        let dep = PlannerPayMethod.deposit.rawValue
        let rows = ((try? context.fetch(FetchDescriptor<PlannerPayment>(predicate: #Predicate {
            $0.deletedAt == nil && $0.method == dep
        }))) ?? []).filter { clientID == nil || $0.clientID == clientID }
        guard !rows.isEmpty else { return [] }
        let events = ((try? context.fetch(FetchDescriptor<PlannerEvent>())) ?? []).filter { $0.deletedAt == nil }
        let map = PlannerPaymentStore.eventMap(events)
        var result: [(payment: PlannerPayment, title: String)] = []
        for row in rows where PlannerPaymentStore.isLive(row, events: map) {
            result.append((payment: row, title: map[row.eventID]?.plainTitle ?? "Занятие"))
        }
        return result
    }

    /// Остатки всех клиентов за один проход.
    static func balances(_ context: ModelContext) -> [UUID: Double] {
        var result: [UUID: Double] = [:]
        for item in topUps(context) { result[item.clientID, default: 0] += item.amount }
        for item in liveSpends(context) { result[item.payment.clientID, default: 0] -= item.payment.amount }
        return result
    }

    static func balance(_ context: ModelContext, clientID: UUID) -> Double {
        var value = topUps(context).filter { $0.clientID == clientID }.reduce(0) { $0 + $1.amount }
        value -= liveSpends(context, clientID: clientID).reduce(0) { $0 + $1.payment.amount }
        return value
    }

    /// Положить деньги на депозит клиента.
    @discardableResult
    static func add(_ context: ModelContext, clientID: UUID, amount: Double, method: PlannerPayMethod) -> PlannerDeposit {
        let item = PlannerDeposit(clientID: clientID, amount: max(0, amount), method: method == .transfer ? .transfer : .cash)
        item.markChanged()
        context.insert(item)
        try? context.save()
        return item
    }

    static func format(_ value: Double) -> String {
        PlannerPricing.format(abs(value) < 0.005 ? 0 : value)
    }
}

// MARK: - Пополнение

/// Окно «Пополнить депозит»: клиент (поиск), сумма, наличные или перевод.
struct PlannerDepositSheet: View {
    init(client: PlannerClientDirectory.Entry? = nil, lockedClient: Bool = false) {
        _client = State(initialValue: client)
        self.lockedClient = lockedClient
    }

    let lockedClient: Bool

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(SyncCoordinator.self) private var sync

    @State private var client: PlannerClientDirectory.Entry?
    @State private var amountText = ""
    @State private var method: PlannerPayMethod = .cash
    @State private var balance: Double?

    private var amount: Double? {
        guard let value = Double(amountText.replacingOccurrences(of: ",", with: ".")), value > 0 else { return nil }
        return value
    }

    var body: some View {
        NavigationStack {
            Form {
                if lockedClient, let client {
                    Section("🙋 Клиент") {
                        Label(client.name, systemImage: "person.fill")
                    }
                } else {
                    PlannerSaleClientSection(client: $client)
                }
                Section("💰 Сколько положили") {
                    HStack {
                        Text("Сумма")
                        Spacer()
                        TextField("0", text: $amountText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 100)
                        Text("₽").foregroundStyle(.secondary)
                    }
                }
                Section("Как пополнили") {
                    Picker("Способ", selection: $method) {
                        Text("💵 Наличные").tag(PlannerPayMethod.cash)
                        Text("💳 Перевод").tag(PlannerPayMethod.transfer)
                    }
                    .pickerStyle(.segmented)
                }
                Section {
                    EmptyView()
                } footer: {
                    if let balance {
                        Text("Сейчас на депозите: \(PlannerDepositStore.format(balance)). Деньги пополнения идут в приход. Списать с депозита можно в записи занятия, способом оплаты «Депозит».")
                    } else {
                        Text("Выбери клиента. Деньги пополнения идут в приход. Списать с депозита можно в записи занятия, способом оплаты «Депозит».")
                    }
                }
            }
            .navigationTitle("Пополнить депозит")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Пополнить", action: save).disabled(client == nil || amount == nil)
                }
            }
            .task(id: client?.id) { refreshBalance() }
        }
        .presentationDetents([.large])
        .environment(\.locale, PlannerCalendar.locale)
    }

    private func refreshBalance() {
        guard let client else { balance = nil; return }
        balance = PlannerDepositStore.balance(context, clientID: client.id)
    }

    private func save() {
        guard let client, let amount else { return }
        PlannerDepositStore.add(context, clientID: client.id, amount: amount, method: method)
        sync.requestSync()
        dismiss()
    }
}

/// Окно с кнопки «доллар» у Насти: две вкладки, абонемент и депозит.
struct PlannerSalesSheet: View {
    let month: Date

    @State private var tab = 0

    var body: some View {
        VStack(spacing: 0) {
            Picker("Что оформить", selection: $tab) {
                Text("📜 Абонемент").tag(0)
                Text("🏦 Депозит").tag(1)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 4)
            if tab == 0 {
                PlannerSubscriptionSaleSheet(month: month)
            } else {
                PlannerDepositSheet()
            }
        }
        .presentationDetents([.large])
    }
}

// MARK: - Карточка клиента

/// Блок «Депозит» в карточке клиента: баланс, быстрое пополнение, история.
struct PlannerDepositSection: View {
    let clientID: UUID
    let clientName: String

    @Environment(\.modelContext) private var context
    @Query private var deposits: [PlannerDeposit]
    @State private var balance: Double = 0
    @State private var showTopUp = false

    init(clientID: UUID, clientName: String) {
        self.clientID = clientID
        self.clientName = clientName
        _deposits = Query(
            filter: #Predicate<PlannerDeposit> { $0.deletedAt == nil && $0.clientID == clientID },
            sort: \PlannerDeposit.at
        )
    }

    var body: some View {
        Section {
            LabeledContent("Баланс", value: PlannerDepositStore.format(balance))
            Button {
                showTopUp = true
            } label: {
                Label("Пополнить депозит", systemImage: "plus.circle.fill")
            }
            NavigationLink {
                PlannerDepositHistoryView(clientID: clientID, name: clientName)
            } label: {
                Label("История депозита", systemImage: "clock.arrow.circlepath")
            }
        } header: {
            Text("🏦 Депозит")
        } footer: {
            Text("Деньги, которые клиент положил заранее. Оплатить занятие с депозита можно в записи, способом «Депозит».")
        }
        .task(id: deposits.count) { balance = PlannerDepositStore.balance(context, clientID: clientID) }
        .sheet(isPresented: $showTopUp, onDismiss: {
            balance = PlannerDepositStore.balance(context, clientID: clientID)
        }) {
            PlannerDepositSheet(client: PlannerClientDirectory.Entry(id: clientID, name: clientName), lockedClient: true)
        }
    }
}

/// Все пополнения и списания депозита одного клиента.
struct PlannerDepositHistoryView: View {
    let clientID: UUID
    let name: String

    @Environment(\.modelContext) private var context
    @Environment(SyncCoordinator.self) private var sync
    @Query private var deposits: [PlannerDeposit]

    private struct SpendRow: Identifiable {
        let id: UUID
        let day: Date
        let title: String
        let amount: Double
    }

    @State private var spends: [SpendRow] = []
    @State private var balance: Double = 0

    init(clientID: UUID, name: String) {
        self.clientID = clientID
        self.name = name
        _deposits = Query(
            filter: #Predicate<PlannerDeposit> { $0.deletedAt == nil && $0.clientID == clientID },
            sort: \PlannerDeposit.at, order: .reverse
        )
    }

    private struct Entry: Identifiable {
        let id: UUID
        let date: Date
        let title: String
        let caption: String
        let value: String
        let topUp: PlannerDeposit?
    }

    private var entries: [Entry] {
        var list: [Entry] = deposits.map {
            Entry(id: $0.syncID, date: $0.at, title: "Пополнение",
                  caption: "\(PlannerCalendar.format($0.at, "d MMM yyyy")) · \($0.methodTitle)",
                  value: "+\(PlannerPricing.format($0.amount))", topUp: $0)
        }
        list += spends.map {
            Entry(id: $0.id, date: $0.day, title: "Оплата занятия",
                  caption: "\(PlannerCalendar.format($0.day, "d MMM yyyy")) · \($0.title)",
                  value: "−\(PlannerPricing.format($0.amount))", topUp: nil)
        }
        return list.sorted { $0.date > $1.date }
    }

    var body: some View {
        List {
            Section {
                LabeledContent("Баланс", value: PlannerDepositStore.format(balance)).font(.headline)
            }
            Section {
                let rows = entries
                if rows.isEmpty { Text("Пока пусто").foregroundStyle(.secondary) }
                ForEach(rows) { row in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.title).font(.body)
                            Text(row.caption).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(row.value).foregroundStyle(row.topUp == nil ? Color.orange : Color.green)
                    }
                    .swipeActions {
                        if let topUp = row.topUp {
                            Button("Удалить", role: .destructive) { remove(topUp) }
                        }
                    }
                }
            } footer: {
                Text("Пополнение можно удалить смахиванием влево, если ввели по ошибке. Оплаты занятий убираются в самой записи.")
            }
        }
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: deposits.count) { reload() }
        .environment(\.locale, PlannerCalendar.locale)
    }

    private func reload() {
        let rows = PlannerDepositStore.liveSpends(context, clientID: clientID)
        spends = rows.map { SpendRow(id: $0.payment.syncID, day: $0.payment.day, title: $0.title, amount: $0.payment.amount) }
        balance = deposits.reduce(0) { $0 + $1.amount } - rows.reduce(0) { $0 + $1.payment.amount }
    }

    private func remove(_ item: PlannerDeposit) {
        item.markDeleted()
        try? context.save()
        sync.requestSync()
    }
}
