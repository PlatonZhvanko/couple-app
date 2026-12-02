import SwiftUI

/// Деньги: заработано, отказы, долги и список должников. Каждый пункт раскрывается.
struct StatisticsMoneyView: View {
    let snapshot: StatisticsSnapshot
    let period: StatisticsPeriod

    private func payments(_ method: PlannerPayMethod) -> [PlannerPayment] {
        snapshot.cashPayments
            .filter { $0.methodValue == method && period.contains($0.day) }
            .sorted { $0.day > $1.day }
    }
    private var cashList: [PlannerPayment] { payments(.cash) }
    private var transferList: [PlannerPayment] { payments(.transfer) }
    private var fineList: [PlannerPayment] {
        snapshot.finePayments.filter { period.contains($0.day) }.sorted { $0.day > $1.day }
    }
    private var soldList: [PlannerSubscription] {
        snapshot.subscriptions.filter { period.contains($0.soldAt) }.sorted { $0.soldAt > $1.soldAt }
    }
    private func topUps(_ method: PlannerPayMethod?) -> [PlannerDeposit] {
        snapshot.deposits
            .filter { period.contains($0.at) && (method == nil || $0.methodValue == method) }
            .sorted { $0.at > $1.at }
    }
    private var depositTotal: Double { topUps(nil).reduce(0) { $0 + $1.amount } }
    /// Оплаты занятий депозитом за период (не приход).
    private var depositSpentList: [PlannerPayment] {
        snapshot.depositSpends.filter { period.contains($0.day) }.sorted { $0.day > $1.day }
    }
    /// Остатки по клиентам на сегодня: все пополнения минус все оплаты с депозита.
    private struct DepositBalance: Identifiable {
        let id: UUID
        let value: Double
    }
    private var depositBalances: [DepositBalance] {
        var map: [UUID: Double] = [:]
        for item in snapshot.deposits { map[item.clientID, default: 0] += item.amount }
        for item in snapshot.depositSpends { map[item.clientID, default: 0] -= item.amount }
        return map.filter { abs($0.value) > 0.004 }
            .map { DepositBalance(id: $0.key, value: $0.value) }
            .sorted { snapshot.name($0.id).localizedCaseInsensitiveCompare(snapshot.name($1.id)) == .orderedAscending }
    }
    private func sum(_ list: [PlannerPayment]) -> Double { list.reduce(0) { $0 + $1.amount } }
    private var sold: Double { soldList.reduce(0) { $0 + $1.amount } }

    /// Занятия периода считаются один раз при создании экрана.
    private let inPeriod: [StatisticsVisit]
    /// Прошедшие занятия без оплаты и неоплаченные штрафы.
    private let debtVisits: [StatisticsVisit]

    init(snapshot: StatisticsSnapshot, period: StatisticsPeriod) {
        self.snapshot = snapshot
        self.period = period
        self.debtVisits = snapshot.visits
            .filter { period.contains($0.day) && ($0.isDebt || $0.isUnpaidFine) }
            .sorted { $0.start > $1.start }
        self.inPeriod = snapshot.visits
            .filter { period.contains($0.day) && $0.start <= .now && !$0.cancelled }
            .sorted { $0.start > $1.start }
    }
    private var paidVisits: [StatisticsVisit] { inPeriod.filter { $0.method.isPaid } }

    private var burnedList: [(sub: PlannerSubscription, left: Double)] {
        snapshot.subscriptions
            .filter { $0.isExpired && period.contains($0.expiresAt) }
            .map { (sub: $0, left: snapshot.left($0)) }
            .filter { $0.left > 0 }
            .sorted { $0.left > $1.left }
    }
    private var burnedTotal: Double { burnedList.reduce(0) { $0 + $1.left } }

    private func visitRow(_ visit: StatisticsVisit, showClient: Bool) -> some View {
        StatisticsDetailRow(
            title: showClient ? snapshot.name(visit.clientID) : visit.eventTitle,
            caption: "\(StatisticsFormat.day(visit.start)) · \(showClient ? visit.eventTitle : visit.method.title)",
            value: PlannerPricing.format(visit.amount)
        )
    }

    private func paymentRow(_ payment: PlannerPayment) -> some View {
        StatisticsDetailRow(
            title: snapshot.name(payment.clientID),
            caption: "\(StatisticsFormat.day(payment.day)) · \(snapshot.eventTitles[payment.eventID] ?? "Занятие")",
            value: PlannerPricing.format(payment.amount)
        )
    }

    var body: some View {
        List {
            Section("💰 Заработано за период") {
                LabeledContent("Всего", value: PlannerPricing.format(sum(cashList) + sum(transferList) + sold + sum(fineList) + depositTotal))
                    .font(.headline)
                StatisticsLine(title: "💵 Наличные", value: PlannerPricing.format(sum(cashList))) {
                    if cashList.isEmpty { Text("Нет оплат").foregroundStyle(.secondary) }
                    ForEach(cashList) { paymentRow($0) }
                }
                StatisticsLine(title: "💳 Переводы", value: PlannerPricing.format(sum(transferList))) {
                    if transferList.isEmpty { Text("Нет оплат").foregroundStyle(.secondary) }
                    ForEach(transferList) { paymentRow($0) }
                }
                StatisticsLine(title: "⚠️ Штрафы за отмены", value: PlannerPricing.format(sum(fineList))) {
                    if fineList.isEmpty { Text("Штрафов нет").foregroundStyle(.secondary) }
                    ForEach(fineList) { paymentRow($0) }
                }
                StatisticsLine(title: "📜 Абонементы (\(soldList.count))", value: PlannerPricing.format(sold)) {
                    if soldList.isEmpty { Text("Продаж нет").foregroundStyle(.secondary) }
                    ForEach(soldList) { sub in
                        StatisticsDetailRow(
                            title: snapshot.name(sub.clientID),
                            caption: "\(StatisticsFormat.day(sub.soldAt)) · \(sub.kindName.isEmpty ? "Абонемент" : sub.kindName)",
                            value: PlannerPricing.format(sub.amount)
                        )
                    }
                }
                StatisticsLine(title: "🏦 Пополнения депозита", value: PlannerPricing.format(depositTotal)) {
                    StatisticsDetailRow(title: "💵 Наличными", value: PlannerPricing.format(topUps(.cash).reduce(0) { $0 + $1.amount }))
                    StatisticsDetailRow(title: "💳 Переводом", value: PlannerPricing.format(topUps(.transfer).reduce(0) { $0 + $1.amount }))
                    if topUps(nil).isEmpty { Text("Пополнений нет").foregroundStyle(.secondary) }
                    ForEach(topUps(nil), id: \.syncID) { item in
                        StatisticsDetailRow(
                            title: snapshot.name(item.clientID),
                            caption: "\(StatisticsFormat.day(item.at)) · \(item.methodTitle)",
                            value: PlannerPricing.format(item.amount)
                        )
                    }
                }
            }

            Section {
                StatisticsLine(title: "Оплачено депозитом", value: PlannerPricing.format(sum(depositSpentList))) {
                    if depositSpentList.isEmpty { Text("Оплат с депозита нет").foregroundStyle(.secondary) }
                    ForEach(depositSpentList) { paymentRow($0) }
                }
                StatisticsLine(title: "Сейчас лежит на депозитах", value: PlannerPricing.format(depositBalances.reduce(0) { $0 + $1.value })) {
                    if depositBalances.isEmpty { Text("Депозитов нет").foregroundStyle(.secondary) }
                    ForEach(depositBalances) { item in
                        StatisticsDetailRow(title: snapshot.name(item.id), value: PlannerPricing.format(item.value))
                    }
                }
            } header: {
                Text("🏦 Депозиты")
            } footer: {
                Text("Пополнение депозита это приход денег, оно входит в «Заработано» (наличные или перевод). Оплата занятия депозитом денег не приносит: они уже посчитаны при пополнении, поэтому в «Заработано» не добавляются.")
            }

            Section("🚗 Машина") {
                StatisticsMyCarSpend(period: period)
                StatisticsPetsSpend(period: period)
            }

            Section("🎾 Занятия") {
                StatisticsLine(title: "Проведено", value: "\(inPeriod.count)") {
                    ForEach(inPeriod) { visitRow($0, showClient: true) }
                }
                StatisticsLine(title: "Оплачено", value: "\(paidVisits.count)") {
                    ForEach(paidVisits) { visitRow($0, showClient: true) }
                }
            }

            Section("📋 Долги") {
                StatisticsLine(
                    title: "Должны всего",
                    value: PlannerPricing.format(debtVisits.reduce(0) { $0 + $1.amount }),
                    bold: true
                ) {
                    if debtVisits.isEmpty { Text("Долгов нет 🎉").foregroundStyle(.secondary) }
                    ForEach(debtVisits) { visit in
                        StatisticsDetailRow(
                            title: snapshot.name(visit.clientID),
                            caption: "\(StatisticsFormat.day(visit.start)) · \(visit.cancelled ? "штраф за отмену" : visit.eventTitle)",
                            value: PlannerPricing.format(visit.amount)
                        )
                    }
                }
            }

            Section {
                if burnedList.isEmpty {
                    Text("Ничего не сгорело").foregroundStyle(.secondary)
                }
                ForEach(burnedList, id: \.sub.syncID) { item in
                    StatisticsLine(title: snapshot.name(item.sub.clientID), value: PlannerPricing.format(item.left)) {
                        StatisticsDetailRow(title: "Оплачено", caption: item.sub.kindName.isEmpty ? "Абонемент" : item.sub.kindName,
                                            value: PlannerPricing.format(item.sub.amount))
                        StatisticsDetailRow(title: "Использовано", value: PlannerPricing.format(item.sub.amount - item.left))
                        StatisticsDetailRow(title: "Срок вышел", value: StatisticsFormat.day(item.sub.expiresAt))
                    }
                }
                if !burnedList.isEmpty {
                    LabeledContent("Сгорело всего", value: PlannerPricing.format(burnedTotal))
                        .font(.headline)
                }
            } header: {
                Text("🔥 Не реализовано (сгорело)")
            } footer: {
                Text("Остаток на абонементе, у которого вышел срок действия в этом периоде.")
            }
        }
    }
}
