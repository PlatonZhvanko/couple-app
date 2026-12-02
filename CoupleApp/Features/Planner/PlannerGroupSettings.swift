import SwiftData
import SwiftUI

/// Настройки групп: готовые виды групп и их постоянные клиенты.
/// Показывается во вкладке «Группы» раздела «Клиенты».
struct PlannerGroupSettingsView: View {
    @Environment(\.modelContext) private var context
    @Environment(SyncCoordinator.self) private var sync

    @Query(filter: #Predicate<PlannerGroupKind> { $0.deletedAt == nil }, sort: \PlannerGroupKind.name)
    private var kinds: [PlannerGroupKind]

    @State private var newName = ""
    @State private var newCategory: PlannerCategory = .group

    private var trimmedName: String { newName.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        List {
            Section {
                ForEach(kinds) { kind in
                    NavigationLink {
                        PlannerGroupEditor(kind: kind)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(kind.name)
                                .font(.body.weight(.medium))
                            Text(kind.memberIDs.isEmpty ? "Без постоянных клиентов" : "Постоянных клиентов: \(kind.memberIDs.count)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                if kinds.isEmpty {
                    Text("Групп пока нет. Добавь первую ниже.")
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("👧👦 Готовые группы")
            } footer: {
                Text("Постоянные клиенты подставляются сами, когда выбираешь группу в журнале. Их можно убрать в конкретной записи.")
            }

            Section("➕ Новая группа") {
                Picker("Тип", selection: $newCategory) {
                    ForEach([PlannerCategory.group, .school]) { item in
                        Text(item.title).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                HStack {
                    TextField("Название", text: $newName)
                        .onSubmit(add)
                    Button(action: add) {
                        Image(systemName: "plus.circle.fill").font(.title3)
                    }
                    .buttonStyle(.borderless)
                    .disabled(trimmedName.isEmpty)
                }
            }
        }
        .onAppear {
            // Старые будущие записи подтягиваются к ценам из настроек групп.
            if PlannerGroupKindStore.reprice(context) { sync.requestSync() }
        }
    }

    private func add() {
        guard !trimmedName.isEmpty else { return }
        PlannerGroupKindStore.ensure(context, name: trimmedName, category: newCategory)
        sync.requestSync()
        newName = ""
    }
}

/// Правка одной группы: название, тип, постоянные клиенты.
struct PlannerGroupEditor: View {
    let kind: PlannerGroupKind

    @Environment(\.modelContext) private var context
    @Environment(SyncCoordinator.self) private var sync
    @Environment(AccountStore.self) private var account
    @Environment(\.dismiss) private var dismiss

    @State private var name: String
    @State private var category: PlannerCategory
    @State private var memberIDs: [UUID]
    @State private var priceText: String
    /// Особые цены клиентов (текстом, пусто — цена группы).
    @State private var clientPriceTexts: [UUID: String]
    @State private var query = ""
    @State private var directory: [PlannerClientDirectory.Entry] = []
    @State private var confirmDelete = false
    @State private var deleted = false

    init(kind: PlannerGroupKind) {
        self.kind = kind
        _name = State(initialValue: kind.name)
        _category = State(initialValue: kind.categoryValue)
        _memberIDs = State(initialValue: kind.memberIDs)
        _priceText = State(initialValue: "\(Int(kind.price.rounded()))")
        _clientPriceTexts = State(initialValue: [:])
    }

    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespaces) }

    private var members: [PlannerClientDirectory.Entry] {
        memberIDs.compactMap { id in directory.first { $0.id == id } }
    }

    private var suggestions: [PlannerClientDirectory.Entry] {
        let pool = directory.filter { !memberIDs.contains($0.id) }
        guard !trimmedQuery.isEmpty else { return Array(pool.prefix(2)) }
        let q = trimmedQuery.lowercased()
        return Array(pool.lazy.filter { $0.matches(q) }.prefix(6))
    }

    private var queryMatchesExisting: Bool {
        directory.contains { $0.name.caseInsensitiveCompare(trimmedQuery) == .orderedSame }
    }

    var body: some View {
        Form {
            Section {
                TextField("Название", text: $name)
                Picker("Тип", selection: $category) {
                    ForEach([PlannerCategory.group, .school]) { item in
                        Text(item.title).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                HStack {
                    Text("Цена с клиента")
                    Spacer()
                    TextField("750", text: $priceText)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 80)
                    Text("₽").foregroundStyle(.secondary)
                }
                PlannerRuleColorRow(key: PlannerColorRule.groupKey(kind.name), fallback: category.color)
            }

            Section {
                ForEach(members) { client in
                    HStack {
                        Label(client.name, systemImage: "person.fill")
                        Spacer()
                        TextField(priceText.isEmpty ? "цена" : priceText, text: clientPriceBinding(client.id))
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 64)
                            .padding(.horizontal, 6)
                            .background(RoundedRectangle(cornerRadius: 6).fill(Color(.tertiarySystemFill)))
                        Text("₽").foregroundStyle(.secondary)
                        Button {
                            memberIDs.removeAll { $0 == client.id }
                        } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }
                        .buttonStyle(.borderless)
                    }
                }
                .onMove { source, destination in
                    var ordered = members.map(\.id)
                    ordered.move(fromOffsets: source, toOffset: destination)
                    let unknown = memberIDs.filter { id in !ordered.contains(id) }
                    memberIDs = ordered + unknown
                }
                HStack {
                    TextField("Добавить клиента", text: $query)
                        .textInputAutocapitalization(.words)
                        .autocorrectionDisabled()
                        .onSubmit(addTyped)
                    if !trimmedQuery.isEmpty && !queryMatchesExisting {
                        Button(action: addTyped) {
                            Image(systemName: "plus.circle.fill").font(.title3)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Новый клиент")
                    }
                }
                if !trimmedQuery.isEmpty && !queryMatchesExisting {
                    Text("Такого клиента нет. Нажми +, чтобы добавить «\(trimmedQuery)» в базу.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                ForEach(suggestions) { client in
                    Button {
                        memberIDs.append(client.id)
                        query = ""
                    } label: {
                        Label(client.name, systemImage: "person")
                    }
                }
            } header: {
                Text("👥 Постоянные клиенты")
            } footer: {
                Text("Они сами добавятся, когда выберешь эту группу при создании записи. Справа можно указать клиенту свою цену, если она не такая, как у группы (пусто — цена группы).")
            }

            if account.current == .partner {
                PlannerCourtAliasSection(key: PlannerCourtAlias.groupKey(kind.name), subject: kind.name)
            }

            Section {
                Button("Удалить группу", role: .destructive) { confirmDelete = true }
            } footer: {
                Text("Старые записи в журнале останутся.")
            }
        }
        .navigationTitle(kind.name)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            directory = PlannerClientDirectory.all(context)
            // Своя стоимость хранится в карточке клиента, здесь показываем то же значение.
            for (id, price) in PlannerPaymentStore.customPrices(context) where clientPriceTexts[id] == nil {
                clientPriceTexts[id] = "\(Int(price.rounded()))"
            }
            if PlannerGroupKindStore.reprice(context, kind: kind) { sync.requestSync() }
        }
        .onDisappear(perform: save)
        .environment(\.editMode, .constant(.active))
        .confirmationDialog("Удалить группу?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Удалить", role: .destructive) {
                deleted = true
                kind.markDeleted()
                try? context.save()
                sync.requestSync()
                dismiss()
            }
        }
    }

    private func clientPriceBinding(_ id: UUID) -> Binding<String> {
        Binding(get: { clientPriceTexts[id] ?? "" }, set: { clientPriceTexts[id] = $0 })
    }

    private func addTyped() {
        let text = trimmedQuery
        guard !text.isEmpty else { return }
        if let existing = directory.first(where: { $0.name.caseInsensitiveCompare(text) == .orderedSame }) {
            if !memberIDs.contains(existing.id) { memberIDs.append(existing.id) }
        } else {
            let created = PlannerClientDirectory.add(name: text, member: account.current, context: context)
            directory.append(created)
            memberIDs.append(created.id)
            sync.requestSync()
        }
        query = ""
    }

    /// Сохраняем при выходе с экрана.
    private func save() {
        guard !deleted else { return }
        let clean = name.trimmingCharacters(in: .whitespaces)
        if !clean.isEmpty { kind.name = clean }
        kind.category = category.rawValue
        let added = memberIDs.filter { !kind.memberIDs.contains($0) }
        let reordered = memberIDs != kind.memberIDs
        kind.memberIDs = memberIDs
        if let value = Double(priceText) { kind.price = max(0, value) }
        kind.markChanged()
        try? context.save()
        // Своя стоимость клиентов хранится в их карточках (одно значение на всё приложение).
        let clients = (try? context.fetch(FetchDescriptor<ClientsClient>(predicate: #Predicate { $0.deletedAt == nil }))) ?? []
        for client in clients where memberIDs.contains(client.syncID) {
            guard let text = clientPriceTexts[client.syncID] else { continue }
            let clean = text.trimmingCharacters(in: .whitespaces)
            let value = clean.isEmpty ? 0 : (Double(clean) ?? client.customPrice)
            if abs(value - client.customPrice) > 0.001 {
                client.customPrice = max(0, value)
                client.markChanged()
            }
        }
        try? context.save()
        // Новые цены сразу ложатся на все будущие занятия (прошедшие не трогаем).
        PlannerGroupKindStore.reprice(context)

        PlannerGroupKindStore.propagate(context, kind: kind, ids: added)
        if reordered { PlannerGroupKindStore.applyOrder(context, kind: kind) }
        sync.requestSync()
    }
}
