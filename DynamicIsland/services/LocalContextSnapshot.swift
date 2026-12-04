/*
 * Atoll (DynamicIsland)
 * Copyright (C) 2024-2026 Atoll Contributors
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 */

import Foundation
import SwiftUI

/// A small, read-only bridge between Felipe's local workflow and the notch.
///
/// The bridge deliberately consumes the same generated `projetos.json` file
/// as the Projetos desktop widget rather than opening repositories itself. It
/// also only reports a recent arrival from the two iCloud INBOX locations used
/// by the iPhone Shortcuts. When Calendar access was already granted elsewhere
/// in the app, it can surface only the timing of an imminent event — never its
/// title, location, notes, or attendees. Nothing is written, moved, uploaded,
/// or indexed.
@MainActor
final class LocalContextSnapshot: ObservableObject {
    static let shared = LocalContextSnapshot()

    enum Kind {
        case inbox
        case attention
        case calendar
        case clear

        var symbol: String {
            switch self {
            case .inbox: "tray.and.arrow.down.fill"
            case .attention: "hammer.fill"
            case .calendar: "calendar.badge.clock"
            case .clear: "checkmark.circle.fill"
            }
        }

        var tint: Color {
            switch self {
            case .inbox: .cyan
            case .attention: .orange
            case .calendar: .indigo
            case .clear: .green
            }
        }
    }

    struct Item {
        let kind: Kind
        let title: String
        let detail: String
    }

    @Published private(set) var item: Item?

    private let refreshInterval: TimeInterval = 45
    private let inboxFreshness: TimeInterval = 2 * 60 * 60
    private let calendarFreshness: TimeInterval = 30 * 60
    private var refreshTimer: Timer?
    private var calendarRefreshTask: Task<Void, Never>?

    private init() {
        refresh()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: refreshInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refresh()
            }
        }
    }

    deinit {
        refreshTimer?.invalidate()
        calendarRefreshTask?.cancel()
    }

    func refresh() {
        publishCurrentItem()

        // `updateLockScreenEvents` reads only when EventKit access has already
        // been granted. It never asks for permission, so opening the notch
        // cannot trigger a surprise privacy prompt.
        calendarRefreshTask?.cancel()
        calendarRefreshTask = Task { [weak self] in
            await CalendarManager.shared.updateLockScreenEvents()
            guard !Task.isCancelled else { return }
            self?.publishCurrentItem()
        }
    }

    private func publishCurrentItem() {
        if let inboxItem = recentInboxItem() {
            item = inboxItem
            return
        }

        if let projectAttention = projectItem(includeClearState: false) {
            item = projectAttention
            return
        }

        if let calendarItem = calendarItem() {
            item = calendarItem
            return
        }

        item = projectItem()
    }

    private func recentInboxItem() -> Item? {
        let manager = FileManager.default
        let resourceKeys: Set<URLResourceKey> = [.contentModificationDateKey, .isDirectoryKey, .isRegularFileKey]

        let newest = inboxURLs
            .flatMap { inbox -> [URL] in
                (try? manager.contentsOfDirectory(at: inbox, includingPropertiesForKeys: Array(resourceKeys), options: [.skipsHiddenFiles])) ?? []
            }
            .compactMap { url -> (URL, Date)? in
                guard let values = try? url.resourceValues(forKeys: resourceKeys),
                      values.isRegularFile == true,
                      let modified = values.contentModificationDate
                else { return nil }
                return (url, modified)
            }
            .max { $0.1 < $1.1 }

        guard let (url, modified) = newest,
              Date().timeIntervalSince(modified) <= inboxFreshness
        else { return nil }

        return Item(
            kind: .inbox,
            title: "Chegou do iPhone",
            detail: url.deletingPathExtension().lastPathComponent
        )
    }

    private func calendarItem() -> Item? {
        let now = Date()
        let candidate = CalendarManager.shared.lockScreenEvents
            .filter { !$0.isAllDay && $0.type.isEvent && $0.end > now }
            .sorted { $0.start < $1.start }
            .first

        guard let event = candidate else { return nil }

        if event.start <= now {
            return Item(
                kind: .calendar,
                title: "Compromisso em curso",
                detail: "Termina \(Self.timeText(for: event.end))"
            )
        }

        let interval = event.start.timeIntervalSince(now)
        guard interval <= calendarFreshness else { return nil }
        let minutes = max(1, Int((interval / 60).rounded(.up)))
        return Item(
            kind: .calendar,
            title: "Próximo compromisso",
            detail: "Começa em \(minutes) min"
        )
    }

    private func projectItem(includeClearState: Bool = true) -> Item? {
        guard let url = projectSnapshotURL(),
              let data = try? Data(contentsOf: url),
              let snapshot = try? JSONDecoder().decode(ProjectSnapshot.self, from: data)
        else { return nil }

        if let changed = snapshot.projetos.first(where: { $0.alteracoes > 0 }) {
            let count = changed.alteracoes
            let noun = count == 1 ? "alteração" : "alterações"
            return Item(
                kind: .attention,
                title: changed.nome,
                detail: "\(count) \(noun) para revisar"
            )
        }

        if let pendingPush = snapshot.projetos.first(where: { $0.aEnviar > 0 }) {
            let count = pendingPush.aEnviar
            let noun = count == 1 ? "commit" : "commits"
            return Item(
                kind: .attention,
                title: pendingPush.nome,
                detail: "\(count) \(noun) para enviar"
            )
        }

        let count = snapshot.projetos.count
        guard includeClearState, count > 0 else { return nil }
        return Item(
            kind: .clear,
            title: "Projetos em dia",
            detail: "\(count) \(count == 1 ? "projeto acompanhado" : "projetos acompanhados")"
        )
    }

    private var inboxURLs: [URL] {
        let library = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
            .appendingPathComponent("Library/Mobile Documents", isDirectory: true)

        return [
            library.appendingPathComponent("com~apple~CloudDocs/INBOX", isDirectory: true),
            library.appendingPathComponent("iCloud~is~workflow~my~workflows/Documents/INBOX", isDirectory: true)
        ]
    }

    private func projectSnapshotURL() -> URL? {
        let groupContainers = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
            .appendingPathComponent("Library/Group Containers", isDirectory: true)
        let candidates = (try? FileManager.default.contentsOfDirectory(
            at: groupContainers,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )) ?? []

        return candidates
            .filter { $0.lastPathComponent.hasSuffix(".dev.fecabrall.projetos") }
            .map { $0.appendingPathComponent("projetos.json") }
            .first(where: { FileManager.default.fileExists(atPath: $0.path) })
    }

    private static func timeText(for date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }
}

private struct ProjectSnapshot: Decodable {
    let projetos: [ProjectSnapshotProject]
}

private struct ProjectSnapshotProject: Decodable {
    let nome: String
    let alteracoes: Int
    let aEnviar: Int
}
