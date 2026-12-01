import AppKit
import SwiftUI

/// The repo's releases, newest first: attachments, then notes. Text attachments show inline, those of the newest
/// release right away; any attachment opens in its default app or downloads to ~/Downloads.
struct RepoReleasesTab: View {
    @Environment(AppState.self) private var app
    var repo: RepoOverview
    @State private var releases = Loader<[GHRelease]>()

    private struct LoadKey: Hashable { var name: String; var tick: Int }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Text("\(repo.releases.totalCount) release(s)").font(.system(size: 12.5)).foregroundStyle(.secondary)
                if releases.isLoading { ProgressView().controlSize(.small) }
                Spacer()
                ExternalLink(title: "All on GitHub", url: repo.url.appendingPathComponent("releases"))
            }
            if let error = releases.error { ErrorBanner(message: error) }
            if let list = releases.value {
                if list.isEmpty { EmptyStateText(text: "Aucune release.").card() }
                ForEach(Array(list.enumerated()), id: \.element.id) { index, release in
                    ReleaseCard(release: release, isLatest: release.tag_name == repo.latestRelease?.tagName,
                                isNewest: index == 0)
                }
                if list.count < repo.releases.totalCount {
                    Text("Les \(list.count) dernières sur \(repo.releases.totalCount) ; les autres sont sur GitHub.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            } else if releases.isLoading {
                ProgressView().frame(maxWidth: .infinity).padding(40)
            }
        }
        .padding(16)
        .task(id: LoadKey(name: repo.nameWithOwner, tick: app.refreshTick)) {
            guard let client = app.client else { return }
            let name = repo.nameWithOwner
            await releases.load("releases-\(name)") { try await client.releases(name) }
        }
    }
}

private struct ReleaseCard: View {
    var release: GHRelease
    var isLatest: Bool
    /// The newest release starts with its notes and text attachments open.
    var isNewest: Bool
    @State private var notesExpanded: Bool?

    var body: some View {
        let notes = release.body?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "tag").foregroundStyle(.secondary)
                Text(release.title).font(.system(size: 13.5, weight: .semibold))
                if release.title != release.tag_name {
                    Text(release.tag_name).font(Theme.monoSmall).foregroundStyle(.secondary)
                }
                if isLatest { Badge(text: "Latest", color: Theme.green) }
                if release.prerelease == true { Badge(text: "Pre-release", color: Theme.yellow) }
                if release.draft == true { Badge(text: "Draft") }
                Spacer()
                if let author = release.author {
                    Text(author.login).font(.system(size: 12)).foregroundStyle(.secondary)
                }
                if let date = release.published_at ?? release.created_at {
                    Text(date.shortAgo).font(.system(size: 12)).foregroundStyle(.secondary)
                        .help(date.formatted(date: .abbreviated, time: .shortened))
                }
                if let url = release.html_url {
                    Button { NSWorkspace.shared.open(url) } label: { Image(systemName: "arrow.up.right") }
                        .buttonStyle(.plain)
                        .foregroundStyle(.tertiary)
                        .help("Ouvrir sur GitHub")
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(Theme.raised)

            if !release.assets.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 0) {
                    Text("Pièces jointes (\(release.assets.count))")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                    ForEach(release.assets) { asset in
                        Divider().opacity(0.4)
                        AssetRow(asset: asset, startsOpen: isNewest)
                    }
                }
            }

            if !notes.isEmpty {
                Divider()
                let expanded = notesExpanded ?? isNewest
                VStack(alignment: .leading, spacing: 6) {
                    if expanded { MarkdownBody(markdown: notes) }
                    Button(expanded ? "Masquer les notes" : "Afficher les notes") { notesExpanded = !expanded }
                        .buttonStyle(.link)
                        .font(.caption)
                }
                .padding(14)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .card()
    }
}

private struct AssetRow: View {
    @Environment(AppState.self) private var app
    var asset: GHRelease.Asset
    var startsOpen: Bool
    @State private var text: String?
    @State private var showing = false
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: asset.isPreviewable ? "doc.text" : "shippingbox").foregroundStyle(.secondary)
                Text(asset.name).font(Theme.mono).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                Text(asset.size.formatted(.byteCount(style: .file))).font(.caption).foregroundStyle(.secondary)
                Text("· \(asset.download_count) téléchargement(s)").font(.caption).foregroundStyle(.tertiary)
                Spacer()
                if busy { ProgressView().controlSize(.mini) }
                if asset.isPreviewable {
                    Button(showing ? "Masquer" : "Afficher") { Task { await togglePreview() } }
                        .disabled(busy)
                }
                Button { Task { await openInDefaultApp() } } label: { Image(systemName: "arrow.up.forward.app") }
                    .disabled(busy)
                    .help("Ouvrir avec l'app par défaut")
                Button { Task { await saveToDownloads() } } label: { Image(systemName: "arrow.down.circle") }
                    .disabled(busy)
                    .help("Télécharger dans ~/Downloads")
            }
            if showing, let text { TextPreview(name: asset.name, text: text) }
            if let error { Text(error).font(.caption).foregroundStyle(Theme.red) }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .task {
            guard startsOpen, asset.isPreviewable, text == nil else { return }
            await togglePreview()
        }
    }

    private func togglePreview() async {
        if showing { showing = false; return }
        if text == nil {
            guard let file = await download() else { return }
            defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
            guard let data = try? Data(contentsOf: file) else { return }
            text = String(decoding: data, as: UTF8.self)
        }
        showing = true
    }

    private func openInDefaultApp() async {
        // The temporary copy stays: the app it opens in may read it later.
        if let file = await download() { NSWorkspace.shared.open(file) }
    }

    private func saveToDownloads() async {
        guard let file = await download() else { return }
        let fm = FileManager.default
        let folder = fm.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        let base = (asset.name as NSString).deletingPathExtension
        let ext = (asset.name as NSString).pathExtension
        // Like a browser, a name already taken gets a number: notes 2.txt.
        var destination = folder.appendingPathComponent(asset.name)
        var n = 2
        while fm.fileExists(atPath: destination.path) {
            destination = folder.appendingPathComponent(ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)")
            n += 1
        }
        do {
            try fm.moveItem(at: file, to: destination)
            try? fm.removeItem(at: file.deletingLastPathComponent())
            NSWorkspace.shared.activateFileViewerSelecting([destination])
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// The asset in a temporary folder of its own, under its real name.
    private func download() async -> URL? {
        guard let client = app.client else { return nil }
        busy = true
        defer { busy = false }
        do {
            let file = try await client.downloadAsset(asset.url, named: asset.name)
            error = nil
            return file
        } catch {
            self.error = error.localizedDescription
            return nil
        }
    }
}

/// A text attachment, selectable and scrollable, with a copy button.
private struct TextPreview: View {
    var name: String
    var text: String

    var body: some View {
        let lineCount = text.reduce(into: 1) { if $1 == "\n" { $0 += 1 } }
        ZStack(alignment: .topTrailing) {
            ScrollView([.vertical, .horizontal]) {
                Text(text.isEmpty ? " " : text)
                    .font(Theme.mono)
                    .textSelection(.enabled)
                    .fixedSize()
                    .padding(10)
            }
            .defaultScrollAnchor(.topLeading, for: .alignment) // text narrower than the box stays on the left
            // A scroll view nested in the page's has no height of its own: size it to the text, up to a limit.
            .frame(height: min(360, CGFloat(lineCount) * 15 + 22))
            CopyButton(label: "Copier") { text }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .padding(6)
        }
        .background(Theme.background, in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(Theme.border))
    }
}
