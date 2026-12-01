import AppKit
import SwiftUI

/// Chronological story of the PR: description → reviews with the threads they opened (and every
/// reply inside them) → general comments, with pushes interleaved at their date.
struct ConversationTab: View {
    @Environment(AppState.self) private var app
    var pr: PRDetail
    var model: PRDetailModel
    var hideResolved: Bool

    var body: some View {
        let timeline = ReviewTimeline.build(reviews: pr.extra.reviews.nodes,
                                            threads: pr.extra.reviewThreads.nodes,
                                            items: pr.extra.timelineItems.nodes)
        LazyVStack(alignment: .leading, spacing: 14) {
            CommentCard(author: pr.summary.author, date: pr.summary.createdAt, url: pr.summary.url,
                        markdown: pr.extra.body, action: "a ouvert la PR", emptyText: "Pas de description.",
                        reactions: ReactionBar(subject: pr.summary.id, groups: pr.extra.reactionGroups,
                                               canReact: pr.extra.viewerCanReact, model: model))
            ForEach(timeline) { entry in
                switch entry {
                case .review(let group):
                    ReviewCard(group: group, model: model, hideResolved: hideResolved)
                case .orphanThread(let thread):
                    if !(hideResolved && thread.isResolved) {
                        ReviewThreadView(thread: thread, model: model)
                    }
                case .comment(let comment):
                    CommentCard(author: comment.author, date: comment.createdAt, url: comment.url,
                                markdown: comment.body, action: "a commenté",
                                reactions: ReactionBar(subject: comment.id, groups: comment.reactionGroups,
                                                       canReact: comment.viewerCanReact, model: model),
                                save: comment.viewerCanUpdate == true ? { text in
                                    await model.edit(.issueComment, id: comment.id, body: text, app: app)
                                } : nil)
                case .commits(let commits):
                    PushedCommits(commits: commits)
                case .event(let type, let event):
                    EventLine(type: type, event: event)
                }
            }
            // `viewerCanDeleteHeadRef` is only nil in caches older than the field, where a missing `headRef` means nothing.
            if pr.summary.state != "OPEN" && pr.extra.headRef == nil && pr.extra.headRepository != nil
                && pr.extra.viewerCanDeleteHeadRef != nil {
                DeletedBranchBanner(branch: pr.summary.headRefName, busy: model.busy.contains("branch")) {
                    Task { await model.restoreHeadBranch(app: app) }
                }
            }
            if pr.summary.state != "MERGED" {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Ajouter un commentaire").font(.system(size: 12.5, weight: .semibold))
                    Composer(placeholder: "Commentaire (markdown)…", submitLabel: "Commenter") { text in
                        await model.comment(text, app: app)
                    }
                }
                .card(padding: 14)
                .padding(.top, 6)
            }
        }
    }
}

/// GitHub's end-of-conversation note once the head branch is gone, with its "Restore branch" button.
private struct DeletedBranchBanner: View {
    var branch: String
    var busy: Bool
    var restore: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.triangle.branch").foregroundStyle(.secondary)
            Text("La branche").foregroundStyle(.secondary)
            BranchChip(name: branch)
            Text("a été supprimée.").foregroundStyle(.secondary)
            Spacer()
            if busy { ProgressView().controlSize(.small) }
            Button("Restaurer la branche", action: restore).disabled(busy)
        }
        .font(.system(size: 12))
        .card(padding: 12)
        .padding(.top, 6)
    }
}

struct AuthorLine: View {
    var author: GHActor?
    var action: String
    var date: Date
    var url: URL?
    /// Shows a pencil that opens the body in an editor, for the viewer's own comments.
    var onEdit: (() -> Void)?

    var body: some View {
        HStack(spacing: 7) {
            Avatar(url: author?.avatarUrl, size: 20)
            Text(author?.login ?? "ghost").font(.system(size: 12.5, weight: .semibold))
            Text(action).font(.system(size: 12)).foregroundStyle(.secondary)
            Text(date.shortAgo).font(.system(size: 12)).foregroundStyle(.secondary)
                .help(date.formatted(date: .abbreviated, time: .shortened))
            Spacer()
            if let onEdit {
                Button(action: onEdit) { Image(systemName: "pencil") }
                    .buttonStyle(.plain)
                    .foregroundStyle(.tertiary)
                    .help("Modifier")
            }
            if let url {
                Button { NSWorkspace.shared.open(url) } label: { Image(systemName: "arrow.up.right") }
                    .buttonStyle(.plain)
                    .foregroundStyle(.tertiary)
                    .help("Ouvrir sur GitHub")
            }
        }
    }
}

struct CommentCard: View {
    var author: GHActor?
    var date: Date
    var url: URL
    var markdown: String
    var action: String
    var emptyText: String?
    var reactions: ReactionBar?
    /// Saves an edited body; nil when the viewer can't edit it.
    var save: ((String) async -> Bool)?
    @State private var editing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            AuthorLine(author: author, action: action, date: date, url: url,
                       onEdit: save != nil && !editing ? { editing = true } : nil)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(Theme.raised)
            Divider()
            VStack(alignment: .leading, spacing: 10) {
                if editing, let save {
                    EditComposer(markdown: markdown, save: save) { editing = false }
                } else if markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(emptyText ?? "").foregroundStyle(.secondary).font(.callout)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    MarkdownBody(markdown: markdown)
                }
                reactions
            }
            .padding(14)
        }
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .card()
    }
}

/// The editor that replaces a comment's body while the viewer edits it; closes once GitHub has the new text.
struct EditComposer: View {
    var markdown: String
    var save: (String) async -> Bool
    var close: () -> Void

    var body: some View {
        Composer(placeholder: "Commentaire (markdown)…", submitLabel: "Enregistrer", autofocus: true,
                 initialText: markdown, onCancel: close) { text in
            let ok = await save(text)
            if ok { close() }
            return ok
        }
    }
}

/// GitHub's reactions under a comment, a review or the description, such as the 👍 Codex leaves on the description
/// instead of a review when it finds nothing. The smiley opens GitHub's eight emojis; clicking a pill adds or removes
/// the viewer's reaction. The viewer's own reactions are highlighted; hovering a pill names who reacted.
struct ReactionBar: View {
    @Environment(AppState.self) private var app
    /// ID of the PR, review or comment the reactions belong to.
    var subject: String
    var groups: [ReactionGroup]?
    /// Nil in detail caches older than the field: read-only until the reload.
    var canReact: Bool?
    var model: PRDetailModel
    @State private var picking = false

    var body: some View {
        let used = (groups ?? []).filter { $0.reactors.totalCount > 0 }
        let canReact = canReact == true
        let busy = model.busy.contains(subject)
        if !used.isEmpty || canReact {
            HStack(spacing: 6) {
                if canReact {
                    Button { picking = true } label: {
                        Image(systemName: "face.smiling")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                            .frame(width: 26, height: 22)
                            .background(Theme.gray.opacity(0.12), in: Capsule())
                            .overlay(Capsule().stroke(Theme.gray.opacity(0.35), lineWidth: 0.5))
                    }
                    .buttonStyle(.plain)
                    .disabled(busy)
                    .help("Ajouter une réaction")
                    .popover(isPresented: $picking, arrowEdge: .bottom) { picker }
                }
                ForEach(used, id: \.content) { group in
                    Button { toggle(group.content) } label: { pill(group) }
                        .buttonStyle(.plain)
                        .disabled(!canReact || busy)
                        .help(tooltip(group))
                }
            }
        }
    }

    private var picker: some View {
        HStack(spacing: 2) {
            ForEach(ReactionGroup.contents, id: \.self) { content in
                let mine = groups?.first { $0.content == content }?.viewerHasReacted == true
                Button {
                    picking = false
                    toggle(content)
                } label: {
                    Text(ReactionGroup.emoji(content))
                        .font(.system(size: 18))
                        .frame(width: 32, height: 32)
                        .background(mine ? Theme.blue.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(6)
    }

    private func pill(_ group: ReactionGroup) -> some View {
        let color = group.viewerHasReacted ? Theme.blue : Theme.gray
        return HStack(spacing: 4) {
            Text(group.emoji)
            Text("\(group.reactors.totalCount)").foregroundStyle(group.viewerHasReacted ? Theme.blue : .secondary)
        }
        .font(.system(size: 12, weight: .medium))
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(color.opacity(0.12), in: Capsule())
        .overlay(Capsule().stroke(color.opacity(0.35), lineWidth: 0.5))
        .contentShape(Capsule())
    }

    private func toggle(_ content: String) {
        Task { await model.toggleReaction(content, on: subject, app: app) }
    }

    private func tooltip(_ group: ReactionGroup) -> String {
        let logins = group.reactors.nodes.compactMap(\.login)
        let others = group.reactors.totalCount - logins.count
        return logins.joined(separator: ", ") + (others > 0 ? " et \(others) autre(s)" : "")
    }
}

/// A review: its verdict, its summary body and, nested underneath, the threads it opened.
struct ReviewCard: View {
    @Environment(AppState.self) private var app
    var group: ReviewGroup
    var model: PRDetailModel
    var hideResolved: Bool
    @State private var bodyExpanded: Bool?
    @State private var editing = false

    var body: some View {
        let review = group.review
        let visible = group.threads.filter { !(hideResolved && $0.isResolved) }
        let hidden = group.threads.count - visible.count
        let hasBody = !review.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        // A review without a summary has nothing to edit; its comments are edited in their threads.
        let canEdit = hasBody && review.viewerCanUpdate == true

        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                AuthorLine(author: review.author, action: verb(review.state), date: review.submittedAt ?? review.createdAt,
                           url: review.url, onEdit: canEdit && !editing ? { editing = true } : nil)
            }
            .overlay(alignment: .trailing) {
                HStack(spacing: 6) {
                    stateBadge(review.state)
                    if !group.threads.isEmpty {
                        Badge(text: "\(group.threads.filter { !$0.isResolved }.count)/\(group.threads.count) ouverts",
                              color: group.threads.allSatisfy(\.isResolved) ? Theme.green : Theme.orange)
                    }
                }
                .padding(.trailing, canEdit ? 50 : 28) // clear of the pencil and link buttons
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(Theme.raised)

            if hasBody {
                Divider()
                // Long bot summaries collapse once their threads are all addressed.
                let expanded = bodyExpanded ?? !(group.threads.allSatisfy(\.isResolved) && !group.threads.isEmpty)
                VStack(alignment: .leading, spacing: 6) {
                    if editing {
                        EditComposer(markdown: review.body, save: { text in
                            await model.edit(.review, id: review.id, body: text, app: app)
                        }) { editing = false }
                    } else if expanded {
                        MarkdownBody(markdown: review.body)
                    }
                    ReactionBar(subject: review.id, groups: review.reactionGroups, canReact: review.viewerCanReact,
                                model: model)
                    Button(expanded ? "Réduire" : "Afficher le résumé de la review") { bodyExpanded = !expanded }
                        .buttonStyle(.link)
                        .font(.caption)
                }
                .padding(14)
            }

            if !group.threads.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(visible) { thread in
                        ReviewThreadView(thread: thread, model: model)
                    }
                    if hidden > 0 {
                        Text("\(hidden) thread(s) résolu(s) masqué(s)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(12)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .card()
        .overlay(alignment: .leading) {
            RoundedRectangle(cornerRadius: 1).fill(stateColor(review.state)).frame(width: 2).padding(.vertical, 8)
        }
    }

    private func verb(_ state: String) -> String {
        switch state {
        case "APPROVED": "a approuvé"
        case "CHANGES_REQUESTED": "demande des changements"
        case "DISMISSED": "review rejetée"
        default: "a reviewé"
        }
    }

    @ViewBuilder private func stateBadge(_ state: String) -> some View {
        switch state {
        case "APPROVED": Badge(text: "Approved", color: Theme.green)
        case "CHANGES_REQUESTED": Badge(text: "Changes requested", color: Theme.red)
        case "DISMISSED": Badge(text: "Dismissed")
        default: Badge(text: "Commented", color: Theme.blue)
        }
    }

    private func stateColor(_ state: String) -> Color {
        switch state {
        case "APPROVED": Theme.green
        case "CHANGES_REQUESTED": Theme.red
        default: Theme.blue.opacity(0.6)
        }
    }
}

struct PushedCommits: View {
    var commits: [CommitInfo]

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Image(systemName: "arrow.up.circle").foregroundStyle(.secondary)
                Text(commits.count == 1 ? "1 commit poussé" : "\(commits.count) commits poussés")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .padding(.leading, 14)
            ForEach(commits) { commit in
                CommitRow(commit: commit, compact: true)
            }
        }
        .padding(.vertical, 4)
    }
}

struct EventLine: View {
    var type: String
    var event: SimpleEvent

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: symbol).foregroundStyle(color)
            Text(event.actor?.login ?? "ghost").fontWeight(.medium)
            Text(text).foregroundStyle(.secondary)
            Text(event.createdAt.shortAgo).foregroundStyle(.tertiary)
        }
        .font(.system(size: 12))
        .padding(.leading, 14)
    }

    private var text: String {
        switch type {
        case "MergedEvent": "a mergé la PR"
        case "ClosedEvent": "a fermé la PR"
        case "ReopenedEvent": "a rouvert la PR"
        case "ReadyForReviewEvent": "a marqué la PR prête pour review"
        case "HeadRefDeletedEvent": "a supprimé la branche"
        case "HeadRefRestoredEvent": "a restauré la branche"
        case "HeadRefForcePushedEvent":
            "a force-push \(event.beforeCommit?.abbreviatedOid ?? "?") → \(event.afterCommit?.abbreviatedOid ?? "?")"
        default: type
        }
    }

    private var symbol: String {
        switch type {
        case "MergedEvent": "arrow.triangle.merge"
        case "ClosedEvent": "xmark.circle"
        case "ReopenedEvent": "arrow.uturn.backward.circle"
        case "HeadRefForcePushedEvent": "arrow.up.forward.circle"
        case "HeadRefDeletedEvent": "trash"
        case "HeadRefRestoredEvent": "arrow.triangle.branch"
        default: "eye"
        }
    }

    private var color: Color {
        switch type {
        case "MergedEvent": Theme.purple
        case "ClosedEvent": Theme.red
        default: .secondary
        }
    }
}
