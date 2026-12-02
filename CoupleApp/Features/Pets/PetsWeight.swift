import Foundation
import SwiftData
import SwiftUI
import UserNotifications

/// Одна запись веса питомца.
@Model
final class PetsWeight: SyncableModel {
    struct Payload: Codable {
        var petID: UUID
        var date: Date
        var weightKg: Double
        var member: String
    }

    static let recordKind = "pets.weight"

    var syncID: UUID = UUID()
    var petID: UUID = UUID()
    var date: Date = Date.now
    var weightKg: Double = 0
    var member: String = CoupleMember.owner.rawValue
    var updatedAt: Date = Date.now
    var deletedAt: Date? = nil
    var needsSync: Bool = true

    init(petID: UUID, weightKg: Double, date: Date = .now, member: CoupleMember) {
        self.petID = petID
        self.weightKg = weightKg
        self.date = date
        self.member = member.rawValue
    }

    init(syncID: UUID, payload: Payload) {
        self.syncID = syncID
        apply(payload)
    }

    var payload: Payload { Payload(petID: petID, date: date, weightKg: weightKg, member: member) }

    func apply(_ payload: Payload) {
        petID = payload.petID
        date = payload.date
        weightKg = payload.weightKg
        member = payload.member
    }
}

enum PetsWeightStore {
    /// Текущий вес питомца в карточке = самая свежая запись истории.
    @MainActor
    static func refreshCurrent(_ context: ModelContext, pet: PetsPet) {
        let id = pet.syncID
        let latest = try? context.fetch(FetchDescriptor<PetsWeight>(
            predicate: #Predicate { $0.deletedAt == nil && $0.petID == id },
            sortBy: [SortDescriptor(\PetsWeight.date, order: .reverse)])).first
        if let latest, abs(pet.weightKg - latest.weightKg) > 0.0001 {
            pet.weightKg = latest.weightKg
            pet.markChanged()
        }
        try? context.save()
    }

    static func text(_ kg: Double) -> String {
        var t = String(format: "%.2f", kg)
        while t.hasSuffix("0") { t.removeLast() }
        if t.hasSuffix(".") { t.removeLast() }
        return t + " кг"
    }
}

/// Запись веса.
struct PetsWeightFormView: View {
    let pet: PetsPet
    let entry: PetsWeight?

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(SyncCoordinator.self) private var sync
    @Environment(AccountStore.self) private var account

    @State private var weightText: String
    @State private var date: Date

    init(pet: PetsPet, entry: PetsWeight?) {
        self.pet = pet
        self.entry = entry
        _weightText = State(initialValue: entry.map { String($0.weightKg) } ?? (pet.weightKg > 0 ? String(pet.weightKg) : ""))
        _date = State(initialValue: entry?.date ?? .now)
    }

    private var value: Double? {
        let v = Double(weightText.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces))
        return (v ?? 0) > 0 ? v : nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Вес, кг") {
                        TextField("0", text: $weightText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                    }
                    DatePicker("Дата", selection: $date, in: ...Date.now, displayedComponents: .date)
                }
                if let entry {
                    Section {
                        Button("Удалить запись", role: .destructive) {
                            entry.markDeleted()
                            try? context.save()
                            PetsWeightStore.refreshCurrent(context, pet: pet)
                            sync.requestSync()
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle("Вес: \(pet.displayName)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить", action: save).disabled(value == nil)
                }
            }
        }
    }

    private func save() {
        guard let value else { return }
        let target = entry ?? PetsWeight(petID: pet.syncID, weightKg: value, date: date, member: account.current)
        target.weightKg = value
        target.date = date
        if entry == nil { context.insert(target) }
        target.markChanged()
        try? context.save()
        PetsWeightStore.refreshCurrent(context, pet: pet)
        sync.requestSync()
        dismiss()
    }
}

/// История веса питомца.
struct PetsWeightHistoryView: View {
    let pet: PetsPet

    @Environment(\.modelContext) private var context
    @Environment(SyncCoordinator.self) private var sync
    @State private var rows: [PetsWeight] = []
    @State private var editing: PetsWeight?
    @State private var adding = false

    var body: some View {
        List {
            if rows.isEmpty {
                Text("Пока нет записей. Нажми «Вес» в карточке или «+».")
                    .foregroundStyle(.secondary)
            }
            ForEach(Array(rows.enumerated()), id: \.element.syncID) { index, row in
                Button { editing = row } label: {
                    HStack {
                        Text(row.date.formatted(date: .long, time: .omitted))
                        Spacer()
                        if index + 1 < rows.count {
                            let diff = row.weightKg - rows[index + 1].weightKg
                            if abs(diff) > 0.0001 {
                                Text(String(format: "%+.2f", diff))
                                    .font(.caption)
                                    .foregroundStyle(diff > 0 ? .orange : .green)
                            }
                        }
                        Text(PetsWeightStore.text(row.weightKg)).font(.body.weight(.semibold))
                    }
                }
                .foregroundStyle(.primary)
            }
        }
        .navigationTitle("Вес: \(pet.displayName)")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Добавить", systemImage: "plus") { adding = true }
            }
        }
        .task { reload() }
        .onChange(of: sync.dataVersion) { _, _ in reload() }
        .sheet(isPresented: $adding, onDismiss: reload) { PetsWeightFormView(pet: pet, entry: nil) }
        .sheet(item: $editing, onDismiss: reload) { PetsWeightFormView(pet: pet, entry: $0) }
    }

    private func reload() {
        let id = pet.syncID
        rows = (try? context.fetch(FetchDescriptor<PetsWeight>(
            predicate: #Predicate { $0.deletedAt == nil && $0.petID == id },
            sortBy: [SortDescriptor(\PetsWeight.date, order: .reverse)]))) ?? []
    }
}

/// Раз в неделю напоминает записать вес. Только для Платони: вызывается лишь на его телефоне.
enum PetsWeightReminder {
    private static let prefix = "pets.weight."

    @MainActor
    static func reschedule(pets: [PetsPet], weights: [PetsWeight], enabled: Bool) {
        let calendar = Calendar.current
        let now = Date.now
        var fires: [(Date, String)] = []
        let alive = pets.filter { $0.deletedAt == nil }
        if enabled && !alive.isEmpty {
            // Когда в последний раз взвешивали каждого; без записей считаем от создания питомца.
            var due: [Date] = []
            for pet in alive {
                let last = weights.filter { $0.deletedAt == nil && $0.petID == pet.syncID }.map(\.date).max() ?? pet.createdAt
                due.append(calendar.date(byAdding: .day, value: 7, to: calendar.startOfDay(for: last)) ?? now)
            }
            var day = due.min() ?? now
            let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
            if day < tomorrow { day = tomorrow }
            for week in 0..<4 {
                guard let d = calendar.date(byAdding: .day, value: 7 * week, to: day),
                      let fire = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: d), fire > now else { continue }
                fires.append((fire, "\(prefix)\(week)"))
            }
        }
        Task {
            let center = UNUserNotificationCenter.current()
            let pending = await center.pendingNotificationRequests()
            center.removePendingNotificationRequests(withIdentifiers: pending.map(\.identifier).filter { $0.hasPrefix(prefix) })
            guard !fires.isEmpty else { return }
            let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
            guard granted else { return }
            for (fire, id) in fires {
                let content = UNMutableNotificationContent()
                content.title = "Мироня"
                content.body = "Пора взвесить котов и записать вес. Раз в неделю достаточно 🐾"
                content.sound = .default
                let comps = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
                try? await center.add(UNNotificationRequest(
                    identifier: id, content: content,
                    trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)))
            }
        }
    }
}
