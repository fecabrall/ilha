/*
 * Atoll (DynamicIsland)
 * Copyright (C) 2024-2026 Atoll Contributors
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 */

import AppKit
import EventKit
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

    /// The three deliberately small states the work surface can communicate.
    /// Keeping this separate from the visual `Kind` lets callers reason about
    /// urgency without parsing a title intended for a person.
    enum State {
        case attention
        case next
        case clear

        var label: String {
            switch self {
            case .attention: "AGORA"
            case .next: "EM BREVE"
            case .clear: "EM DIA"
            }
        }
    }

    enum Source: String, CaseIterable {
        case inbox
        case projects
        case calendar
    }

    enum SourceHealth {
        case ready
        case stale
        case unavailable
        case unknown
    }

    struct SourceStatus {
        let source: Source
        let health: SourceHealth
        let updatedAt: Date?
    }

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
        let action: Action?
    }

    enum Action {
        /// Opens the containing INBOX in Finder. The app never moves the item.
        case revealInbox(URL)
    }

    /// Versioned in-memory contract for the Island and future local clients.
    /// It expires on the same cadence as the refresh timer, so no surface has
    /// permission to treat an old work signal as current context.
    struct Snapshot {
        static let version = 2

        let version: Int
        let state: State
        let item: Item?
        let sources: [SourceStatus]
        let refreshedAt: Date
        let expiresAt: Date
    }

    @Published private(set) var snapshot: Snapshot?

    /// Compatibility convenience for the existing notch view.
    var item: Item? { snapshot?.item }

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

    func performAction(for item: Item) {
        guard let action = item.action else { return }
        switch action {
        case .revealInbox(let inbox):
            guard FileManager.default.fileExists(atPath: inbox.path) else { return }
            NSWorkspace.shared.open(inbox)
        }
    }

    private func publishCurrentItem() {
        let now = Date()
        let sourceStatus = currentSourceStatus(now: now)

        if let inboxItem = recentInboxItem() {
            publish(inboxItem, state: .attention, sources: sourceStatus, now: now)
            return
        }

        if let projectAttention = projectItem(includeClearState: false) {
            publish(projectAttention, state: .attention, sources: sourceStatus, now: now)
            return
        }

        if let calendarItem = calendarItem() {
            publish(calendarItem, state: .next, sources: sourceStatus, now: now)
            return
        }

        publish(projectItem(), state: .clear, sources: sourceStatus, now: now)
    }

    private func publish(_ item: Item?, state: State, sources: [SourceStatus], now: Date) {
        snapshot = Snapshot(
            version: Snapshot.version,
            state: state,
            item: item,
            sources: sources,
            refreshedAt: now,
            expiresAt: now.addingTimeInterval(refreshInterval)
        )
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
            detail: url.deletingPathExtension().lastPathComponent,
            action: .revealInbox(url.deletingLastPathComponent())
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
                detail: "Termina \(Self.timeText(for: event.end))",
                action: nil
            )
        }

        let interval = event.start.timeIntervalSince(now)
        guard interval <= calendarFreshness else { return nil }
        let minutes = max(1, Int((interval / 60).rounded(.up)))
        return Item(
            kind: .calendar,
            title: "Próximo compromisso",
            detail: "Começa em \(minutes) min",
            action: nil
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
                detail: "\(count) \(noun) para revisar",
                action: nil
            )
        }

        if let pendingPush = snapshot.projetos.first(where: { $0.aEnviar > 0 }) {
            let count = pendingPush.aEnviar
            let noun = count == 1 ? "commit" : "commits"
            return Item(
                kind: .attention,
                title: pendingPush.nome,
                detail: "\(count) \(noun) para enviar",
                action: nil
            )
        }

        let count = snapshot.projetos.count
        guard includeClearState, count > 0 else { return nil }
        return Item(
            kind: .clear,
            title: "Projetos em dia",
            detail: "\(count) \(count == 1 ? "projeto acompanhado" : "projetos acompanhados")",
            action: nil
        )
    }

    private func currentSourceStatus(now: Date) -> [SourceStatus] {
        [inboxSourceStatus(), projectSourceStatus(now: now), calendarSourceStatus()]
    }

    private func inboxSourceStatus() -> SourceStatus {
        let available = inboxURLs.contains { FileManager.default.fileExists(atPath: $0.path) }
        return SourceStatus(source: .inbox, health: available ? .ready : .unavailable, updatedAt: nil)
    }

    private func projectSourceStatus(now: Date) -> SourceStatus {
        guard let url = projectSnapshotURL(),
              let values = try? url.resourceValues(forKeys: [.contentModificationDateKey]),
              let modified = values.contentModificationDate
        else {
            return SourceStatus(source: .projects, health: .unavailable, updatedAt: nil)
        }

        // The Projetos agent refreshes every ten minutes. Beyond eleven, the
        // Island may still show the data but exposes it as stale to clients.
        let health: SourceHealth = now.timeIntervalSince(modified) <= 11 * 60 ? .ready : .stale
        return SourceStatus(source: .projects, health: health, updatedAt: modified)
    }

    private func calendarSourceStatus() -> SourceStatus {
        let status = CalendarManager.shared.calendarAuthorizationStatus
        let health: SourceHealth
        switch status {
        case .authorized, .fullAccess:
            health = .ready
        case .denied, .restricted, .writeOnly:
            health = .unavailable
        case .notDetermined:
            health = .unknown
        @unknown default:
            health = .unknown
        }
        return SourceStatus(source: .calendar, health: health, updatedAt: nil)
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
