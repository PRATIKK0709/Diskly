//
//  AdvancedFilters.swift
//  Diskly
//
//  Size, date, file-type, path and "not opened" filters for the file list.
//  Kept as a small value type so it can drive `.task(id:)` cleanly.
//

import SwiftUI

// MARK: - Filter options

nonisolated enum SizeFilter: String, CaseIterable, Identifiable, Sendable {
    case any, under100MB, over100MB, over500MB, over1GB, over5GB

    var id: String { rawValue }

    var title: String {
        switch self {
        case .any: "Any size"
        case .under100MB: "Under 100 MB"
        case .over100MB: "Over 100 MB"
        case .over500MB: "Over 500 MB"
        case .over1GB: "Over 1 GB"
        case .over5GB: "Over 5 GB"
        }
    }

    var minBytes: Int64? {
        switch self {
        case .any, .under100MB: nil
        case .over100MB: 100_000_000
        case .over500MB: 500_000_000
        case .over1GB: 1_000_000_000
        case .over5GB: 5_000_000_000
        }
    }

    var maxBytes: Int64? {
        self == .under100MB ? 100_000_000 : nil
    }
}

nonisolated enum DateFilter: String, CaseIterable, Identifiable, Sendable {
    case any, week, month, quarter, year, olderThanYear

    var id: String { rawValue }

    var title: String {
        switch self {
        case .any: "Any date"
        case .week: "Last 7 days"
        case .month: "Last 30 days"
        case .quarter: "Last 90 days"
        case .year: "Last year"
        case .olderThanYear: "Older than 1 year"
        }
    }

    func matches(_ date: Date?) -> Bool {
        guard self != .any else { return true }
        guard let date else { return false }
        let now = Date()
        switch self {
        case .any:
            return true
        case .week:
            return date >= now.addingTimeInterval(-7 * 86_400)
        case .month:
            return date >= now.addingTimeInterval(-30 * 86_400)
        case .quarter:
            return date >= now.addingTimeInterval(-90 * 86_400)
        case .year:
            return date >= now.addingTimeInterval(-365 * 86_400)
        case .olderThanYear:
            return date < now.addingTimeInterval(-365 * 86_400)
        }
    }
}

nonisolated enum OpenedFilter: String, CaseIterable, Identifiable, Sendable {
    case any, neverOpened, not30, not90, not180

    var id: String { rawValue }

    var title: String {
        switch self {
        case .any: "Any usage"
        case .neverOpened: "Never opened"
        case .not30: "Not opened in 30 days"
        case .not90: "Not opened in 90 days"
        case .not180: "Not opened in 180 days"
        }
    }

    func matches(lastOpened: Date?, modified: Date?) -> Bool {
        switch self {
        case .any:
            return true
        case .neverOpened:
            return lastOpened == nil
        case .not30:
            return stale(lastOpened: lastOpened, modified: modified, days: 30)
        case .not90:
            return stale(lastOpened: lastOpened, modified: modified, days: 90)
        case .not180:
            return stale(lastOpened: lastOpened, modified: modified, days: 180)
        }
    }

    private func stale(lastOpened: Date?, modified: Date?, days: Int) -> Bool {
        // A file that has never been opened counts as stale regardless of age.
        guard let lastOpened else { return true }
        return lastOpened < Date().addingTimeInterval(-Double(days) * 86_400)
    }
}

// MARK: - Filter value

nonisolated struct AdvancedFilter: Equatable, Sendable {
    var size: SizeFilter = .any
    var date: DateFilter = .any
    var opened: OpenedFilter = .any
    var kinds: Set<FileKind> = []
    var path: String = ""

    var isActive: Bool { activeCount > 0 }

    var activeCount: Int {
        var count = 0
        if size != .any { count += 1 }
        if date != .any { count += 1 }
        if opened != .any { count += 1 }
        if !kinds.isEmpty { count += 1 }
        if !path.trimmingCharacters(in: .whitespaces).isEmpty { count += 1 }
        return count
    }

    mutating func reset() {
        self = AdvancedFilter()
    }

    func matches(_ item: StorageItem) -> Bool {
        if let min = size.minBytes, item.size < min { return false }
        if let max = size.maxBytes, item.size > max { return false }
        if !date.matches(item.modified) { return false }
        if !kinds.isEmpty, !kinds.contains(item.fileKind) { return false }
        if !opened.matches(lastOpened: item.lastOpened, modified: item.modified) { return false }

        let query = path.trimmingCharacters(in: .whitespaces)
        if !query.isEmpty,
           !DiskScanner.abbreviate(item.url.path).localizedCaseInsensitiveContains(query) {
            return false
        }
        return true
    }
}

// MARK: - Filter bar

struct FilterBar: View {
    @Environment(\.fileColumns) private var columns
    @Binding var filter: AdvancedFilter

    private var kindsTitle: String {
        switch filter.kinds.count {
        case 0: "Any type"
        case 1: filter.kinds.first?.title ?? "1 type"
        default: "\(filter.kinds.count) types"
        }
    }

    var body: some View {
        HStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    Menu {
                        ForEach(SizeFilter.allCases) { option in
                            Button {
                                filter.size = option
                            } label: {
                                if filter.size == option {
                                    Label(option.title, systemImage: "checkmark")
                                } else {
                                    Text(option.title)
                                }
                            }
                        }
                    } label: {
                        FilterPill(icon: "ruler",
                                   title: filter.size == .any ? "Size" : filter.size.title,
                                   active: filter.size != .any)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()

                    Menu {
                        ForEach(DateFilter.allCases) { option in
                            Button {
                                filter.date = option
                            } label: {
                                if filter.date == option {
                                    Label(option.title, systemImage: "checkmark")
                                } else {
                                    Text(option.title)
                                }
                            }
                        }
                    } label: {
                        FilterPill(icon: "calendar",
                                   title: filter.date == .any ? "Modified" : filter.date.title,
                                   active: filter.date != .any)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()

                    Menu {
                        ForEach(OpenedFilter.allCases) { option in
                            Button {
                                filter.opened = option
                            } label: {
                                if filter.opened == option {
                                    Label(option.title, systemImage: "checkmark")
                                } else {
                                    Text(option.title)
                                }
                            }
                        }
                    } label: {
                        FilterPill(icon: "eye",
                                   title: filter.opened == .any ? "Opened" : filter.opened.title,
                                   active: filter.opened != .any)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()

                    Menu {
                        ForEach(FileKind.allCases) { kind in
                            Button {
                                if filter.kinds.contains(kind) {
                                    filter.kinds.remove(kind)
                                } else {
                                    filter.kinds.insert(kind)
                                }
                            } label: {
                                if filter.kinds.contains(kind) {
                                    Label(kind.title, systemImage: "checkmark")
                                } else {
                                    Label(kind.title, systemImage: kind.symbol)
                                }
                            }
                        }
                        if !filter.kinds.isEmpty {
                            Divider()
                            Button("Clear types") { filter.kinds.removeAll() }
                        }
                    } label: {
                        FilterPill(icon: "square.grid.2x2",
                                   title: kindsTitle,
                                   active: !filter.kinds.isEmpty)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                }
            }

            HStack(spacing: 5) {
                Image(systemName: "text.magnifyingglass")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(filter.path.isEmpty ? .secondary : Theme.accent)
                TextField("Path contains…", text: $filter.path)
                    .textFieldStyle(.plain)
                    .font(.caption)
                    .frame(width: min(150, max(86, columns.width - 490)))
                if !filter.path.isEmpty {
                    Button {
                        filter.path = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(Capsule().fill(Color.primary.opacity(0.05)))
            .overlay(Capsule().stroke(filter.path.isEmpty ? .clear : Theme.accent.opacity(0.3), lineWidth: 1))

            if filter.isActive {
                Button {
                    withAnimation(.smooth(duration: 0.25)) { filter.reset() }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "xmark")
                            .font(.system(size: 8, weight: .bold))
                        Text("Clear")
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Color.primary.opacity(0.05)))
                }
                .buttonStyle(.plain)
                .transition(.scale(scale: 0.85).combined(with: .opacity))
            }
        }
        .animation(.smooth(duration: 0.25), value: filter)
    }
}

private struct FilterPill: View {
    let icon: String
    let title: String
    let active: Bool

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .semibold))
            Text(title)
                .font(.caption.weight(.medium))
                .lineLimit(1)
            if active {
                Circle()
                    .fill(Theme.accent)
                    .frame(width: 5, height: 5)
            }
        }
        .foregroundStyle(active ? Theme.accent : Color.primary)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Capsule().fill(active ? Theme.accent.opacity(0.12) : Color.primary.opacity(0.05)))
        .overlay(Capsule().stroke(active ? Theme.accent.opacity(0.3) : .clear, lineWidth: 1))
    }
}
