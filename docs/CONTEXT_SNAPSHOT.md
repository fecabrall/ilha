# Local Context Snapshot v2

The Island's work context is intentionally a small, local read model. It is
not an agent and it does not mutate a repository, file, or calendar event.

```text
iPhone INBOXes ─────┐
Projetos snapshot ──┼─> LocalContextSnapshot ─> quiet Island surface
Calendar timing ────┘       (45-second TTL)
```

## Contract

`LocalContextSnapshot.Snapshot` is versioned (`2`) and contains:

- `state`: `attention`, `next`, or `clear`;
- one optional human-facing item;
- health for the `inbox`, `projects`, and `calendar` sources;
- `refreshedAt` and `expiresAt` timestamps.

Priority is deterministic: a recent INBOX arrival, a project with local work
or pending commits, an active/imminent calendar event, then the clear project
state. An item expires after 45 seconds and is recomputed on the next refresh.

## Privacy boundary

| Source | Reads | Never reads or changes |
|---|---|---|
| iPhone INBOX | newest file name and modification date | file contents, movement, deletion, upload |
| Projetos | generated read-only JSON with git counts | repositories or git commands |
| Calendar | only active/starting-soon timing after existing permission | title, location, notes, attendees, permission prompts |

The only action route is for an INBOX item: it opens the containing folder in
Finder. It does not select, open, rename, move, or share the file.

## Source health

`ready` means the source is available; `stale` means the Projetos JSON is more
than eleven minutes old (the producer normally writes every ten); `unavailable`
means the source cannot be reached; and `unknown` is used before Calendar
permission has been determined. Health is metadata for local clients and is not
shown as sensitive content in the notch.

## Why this exists beside Spotlight

Spotlight owns universal system search and app actions. This snapshot owns only
the current local workflow signal; it does not replace Spotlight or claim to be
a general-purpose assistant.
