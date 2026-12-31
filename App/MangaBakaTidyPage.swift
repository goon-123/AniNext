import SwiftUI
import UIKit
import AnimeCore

// The tidy MangaBaka page: More Info as rows, chips and shelves, and Similar as
// one grid. Read is in MangaBakaReadSection.swift.

/// "Began   February 7, 2022".
struct MangaBakaFactRow: View {
    let label: String
    let value: String
    var opens = false
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(label).font(.subheadline).foregroundStyle(.secondary).lineLimit(1).fixedSize()
            Text(value).font(.callout.weight(.medium)).multilineTextAlignment(.trailing).lineLimit(opens ? 2 : nil)
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .trailing)
            if opens { Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true) }
        }.padding(.vertical, 10).frame(minHeight: 52).contentShape(Rectangle()).accessibilityElement(children: .combine)
    }
}

// MARK: More Info

struct MangaBakaTidyInfo: View {
    @Environment(\.stackNavigator) private var navigator
    let series: MangaBakaSeries
    let blocks: [MangaBakaInfoBlock]
    var refreshToken = 0
    private enum Names: String, Identifiable { case publishers, titles; var id: String { rawValue } }
    @State private var list: Names?
    private var publishers: [MangaBakaPublisher] {
        Array(Set(series.publishers.filter { !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }))
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            ForEach(blocks) { block($0) }
        }.sheet(item: $list) { list in
            AppNavigationStack {
                Group { if list == .publishers { publisherList } else { titleList } }
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { self.list = nil } } }
            }.presentationDetents([.medium, .large])
        }
    }
    @ViewBuilder private func block(_ block: MangaBakaInfoBlock) -> some View {
        switch block {
        case .information: information
        case .tags: MangaBakaSeriesTags(series: series)
        case .ratings: ratings
        case .covers: MangaBakaCoverGallery(series: series, refreshToken: refreshToken, look: .row).accessibilityElement(children: .contain).accessibilityIdentifier("series-artwork")
        case .anime: MangaBakaAnimeSection(series: series, refreshToken: refreshToken)
        case .links: sites
        }
    }
    private struct Fact: Identifiable { let label: String, value: String; var list: Names?; var id: String { label } }
    private var facts: [Fact] {
        let titles = series.otherTitles.map(\.title), publishers = self.publishers.map(\.name)
        var result: [Fact] = []
        func add(_ label: String, _ value: String?, _ list: Names? = nil) {
            if let value, !value.isEmpty { result.append(Fact(label: label, value: value, list: list)) }
        }
        add(L("Story"), series.authors.joined(separator: ", "))
        add(L("Art"), series.artists.joined(separator: ", "))
        add(L("Began"), series.publishedStart.map(MangaBakaPageText.date))
        add(L("Ended"), series.publishedEnd.map(MangaBakaPageText.date))
        add(publishers.count == 1 ? L("Publisher") : L("Publishers"), MangaBakaPageText.first(of: publishers), .publishers)
        add(titles.count == 1 ? L("Other title") : L("Other titles"), MangaBakaPageText.first(of: titles), .titles)
        return result
    }
    @ViewBuilder private var information: some View {
        let facts = self.facts
        if !facts.isEmpty {
            VStack(spacing: 0) {
                ForEach(facts) { fact in
                    if fact.id != facts.first?.id { HomeLine() }
                    if let list = fact.list {
                        Button { self.list = list } label: { MangaBakaFactRow(label: fact.label, value: fact.value, opens: true) }
                            .buttonStyle(.plain).accessibilityIdentifier("mangabaka-info-" + list.rawValue)
                    } else { MangaBakaFactRow(label: fact.label, value: fact.value) }
                }
            }.padding(.horizontal, 16).background(Theme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .accessibilityElement(children: .contain).accessibilityIdentifier("mangabaka-information")
        }
    }
    private var publisherList: some View {
        List(publishers, id: \.self) { publisher in
            Button {
                list = nil
                navigator?.open(MangaBakaBrowseRoute(query: .init(publisher: publisher)))
            } label: {
                HStack { Text(publisher.name); Spacer(); Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary) }
                    .frame(minHeight: 36).contentShape(Rectangle())
            }.buttonStyle(SheetTapStyle()).accessibilityLabel(L("Browse series from \(publisher.name)"))
        }.navigationTitle("Publishers")
    }
    private var titleList: some View {
        List {
            Section {
                ForEach(Array(series.otherTitles.enumerated()), id: \.offset) { _, title in MangaBakaCopyRow(title: title.title, language: title.language) }
            } footer: { Text("Tap a title to copy it.") }
        }.navigationTitle("Other titles").accessibilityIdentifier("mangabaka-other-titles")
    }
    @ViewBuilder private var ratings: some View {
        let ratings = series.sourceRatings
        if !ratings.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Ratings").font(.title3.bold()).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Text(ratings.count == 1 ? "1 site" : "\(ratings.count) sites").font(.subheadline).foregroundStyle(.secondary)
                }.frame(minHeight: 44)
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 12) {
                    ForEach(ratings, id: \.provider) { ratingRow($0) }
                }.padding(16).background(Theme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            }.accessibilityElement(children: .contain).accessibilityIdentifier("mangabaka-ratings")
        }
    }
    private func ratingRow(_ rating: MangaBakaSourceRating) -> some View {
        let share = CGFloat(rating.score) / 100
        let shown = rating.score.formatted(.number.precision(.fractionLength(0))) + "%"
        let spoken = rating.provider + ", " + L("\(rating.score.formatted(.number.precision(.fractionLength(0...1)))) percent")
        return GridRow {
            Text(rating.provider).font(.subheadline).lineLimit(1)
            Capsule().fill(Spotlight.panel).frame(height: 8)
                .overlay(alignment: .leading) {
                    GeometryReader { room in Capsule().fill(Theme.accent).frame(width: room.size.width * share) }
                }
            Text(shown).font(.subheadline.weight(.semibold)).monospacedDigit().gridColumnAlignment(.trailing)
        }.accessibilityElement(children: .ignore).accessibilityLabel(spoken)
    }
    private var sites: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("On other sites").font(.title3.bold()).frame(minHeight: 44).accessibilityAddTraits(.isHeader)
            MangaBakaFlowLayout {
                ForEach(series.sites) { site in
                    Link(destination: site.url) {
                        HStack(spacing: 6) { Text(site.name).lineLimit(1); Image(systemName: "arrow.up.right").imageScale(.small).foregroundStyle(.secondary).accessibilityHidden(true) }
                            .font(.subheadline.weight(.medium)).padding(.horizontal, 15).frame(minHeight: 44).background(Spotlight.panel, in: Capsule()).contentShape(Capsule())
                    }.buttonStyle(.plain)
                }
            }
        }.accessibilityElement(children: .contain).accessibilityIdentifier("mangabaka-sites")
    }
}

private struct MangaBakaCopyRow: View {
    let title: String
    let language: String
    @State private var copied = false
    var body: some View {
        Button {
            UIPasteboard.general.string = title
            copied = true
        } label: {
            HStack(spacing: 12) {
                Text(title).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                if copied { Label("Copied", systemImage: "checkmark").font(.footnote.weight(.semibold)).foregroundStyle(LinkStyle.tint) }
                else { Text(language.uppercased()).font(.footnote.monospaced()).foregroundStyle(.secondary) }
            }.frame(minHeight: 36).contentShape(Rectangle())
        }.buttonStyle(SheetTapStyle()).accessibilityHint("Copies this title")
    }
}

// MARK: Similar

@MainActor
final class MangaBakaSimilarModel: ObservableObject {
    @Published private(set) var items: [MangaBakaRelatedKind: [MangaBakaRelatedSeries]] = [:]
    @Published private(set) var errors: [MangaBakaRelatedKind: String] = [:]
    private var keys: [MangaBakaRelatedKind: String] = [:]
    func load(_ kind: MangaBakaRelatedKind, series: MangaBakaSeries, filter: MangaBakaContentFilter, key: String, refresh: Bool, api: MangaBakaClient) async {
        guard keys[kind] != key || items[kind] == nil else { return }
        if keys[kind] != nil, keys[kind] != key { items[kind] = nil }
        errors[kind] = nil
        do {
            let found = try await api.related(id: series.id, kind: kind, contentFilter: filter, refresh: refresh)
            try Task.checkCancellation()
            items[kind] = found; keys[kind] = key
        } catch is CancellationError {} catch { if !Task.isCancelled { errors[kind] = error.localizedDescription } }
    }
}

/// Sequels and spin-offs on top, then one grid: titles with the same tags, titles
/// its readers like, or the stacks it is in.
struct MangaBakaTidySimilar: View {
    @EnvironmentObject private var account: MangaBakaStore
    @EnvironmentObject private var preferences: AppStore
    @StateObject private var model = MangaBakaSimilarModel()
    let series: MangaBakaSeries
    var refreshToken = 0
    enum Part: String, CaseIterable { case tags = "Same tags", readers = "Readers like", stacks = "In stacks" }
    @State private var part = Part.tags
    @State private var showsAllRelated = false
    @State private var retry = 0
    private var filter: MangaBakaContentFilter { preferences.mangaBakaContent }
    private var key: String {
        let ratings = filter.ratings.map(\.rawValue).sorted().joined(separator: ",")
        return "\(series.id)-\(ratings)-\(filter.includeUnrated)-\(retry)-\(refreshToken)"
    }
    private var kind: MangaBakaRelatedKind { part == .readers ? .readers : .similar }
    private func items(_ kind: MangaBakaRelatedKind) -> [MangaBakaRelatedSeries]? {
        model.items[kind].map { $0.filter { $0.series.isVisible(contentFilter: filter) } }
    }
    var body: some View {
        let related = items(.relationships) ?? []
        VStack(alignment: .leading, spacing: 18) {
            if !related.isEmpty {
                VStack(spacing: 10) {
                    ForEach(showsAllRelated ? related : Array(related.prefix(2))) { MangaBakaRelatedCard(item: $0) }
                    if related.count > 2 {
                        Button(showsAllRelated ? "Show fewer" : "All \(related.count) related series") { showsAllRelated.toggle() }
                            .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent).frame(minHeight: 44).accessibilityIdentifier("series-related-all")
                    }
                }.accessibilityElement(children: .contain).accessibilityIdentifier("series-related")
            }
            Picker("Similar series", selection: $part) {
                ForEach(Part.allCases, id: \.self) { Text(tr($0.rawValue)).tag($0) }
            }.pickerStyle(.segmented).controlSize(.large).accessibilityIdentifier("series-similar-picker")
            if part == .stacks { MangaBakaSeriesStacks(series: series) } else { grid(without: Set(related.map(\.id))) }
        }
        .task(id: key) { await load(.relationships) }
        .task(id: key + part.rawValue) { if part != .stacks { await load(kind) } }
    }
    @ViewBuilder private func grid(without related: Set<Int>) -> some View {
        if let found = items(kind)?.filter({ !related.contains($0.id) }) {
            if found.isEmpty {
                Text(part == .readers ? "MangaBaka doesn't know what its readers like yet." : "MangaBaka has no similar series yet.").font(.subheadline).foregroundStyle(.secondary).padding(.vertical, 12)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 104, maximum: 170), spacing: 12, alignment: .top)], alignment: .leading, spacing: 18) {
                    ForEach(found) { item in
                        NavigationLink(value: MangaBakaSeriesRoute(series: item.series)) {
                            MangaBakaSimilarCell(series: item.series, why: why(item))
                        }.buttonStyle(.plain).accessibilityIdentifier("similar-series-\(item.id)")
                    }
                }.accessibilityElement(children: .contain).accessibilityIdentifier("series-similar-grid")
            }
        } else if let error = model.errors[kind] { NoticeView(message: error) { retry += 1 } } else {
            ProgressView().frame(maxWidth: .infinity, minHeight: 160)
        }
    }
    private func why(_ item: MangaBakaRelatedSeries) -> String? {
        if part == .readers { return item.sharedReaders.map { L("\(MangaBakaPageText.short($0)) readers") } }
        guard let tags = item.sharedTags else { return nil }
        return tags == 1 ? L("1 tag") : L("\(tags) tags")
    }
    private func load(_ kind: MangaBakaRelatedKind) async {
        await model.load(kind, series: series, filter: filter, key: key, refresh: retry > 0 || refreshToken > 0, api: account.api)
    }
}

private struct MangaBakaRelatedCard: View {
    @EnvironmentObject private var account: MangaBakaStore
    @StateObject private var details = MangaBakaCardDetails()
    let item: MangaBakaRelatedSeries
    var body: some View {
        let series = details.complete(item.series)
        let facts = [series.statusLabel, series.totalChapters.map { L("\($0.formatted()) ch.") }].compactMap { $0 }.joined(separator: ", ")
        NavigationLink(value: MangaBakaSeriesRoute(series: item.series)) {
            HStack(spacing: 14) {
                MangaBakaCover(series: series, width: 84, cornerRadius: 12)
                VStack(alignment: .leading, spacing: 5) {
                    Text(MangaBakaPageText.relation(item.relationship)).font(.footnote.weight(.semibold)).foregroundStyle(LinkStyle.tint)
                    Text(series.displayTitle).font(.headline).lineLimit(3).multilineTextAlignment(.leading)
                    HStack(spacing: 9) {
                        MangaBakaScore(series: series)
                        if !facts.isEmpty { Text(facts).foregroundStyle(.secondary).lineLimit(1) }
                    }.font(.footnote)
                }.frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
            }.padding(12).background(Theme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous)).contentShape(RoundedRectangle(cornerRadius: 20))
        }.buttonStyle(.plain).accessibilityIdentifier("related-series-\(item.id)").onAppear { account.needDetails(item.series) }
    }
}

private struct MangaBakaScore: View {
    let series: MangaBakaSeries
    var body: some View {
        if let rating = series.rating, rating > 0 {
            HStack(spacing: 3) {
                Image(systemName: "star.fill").imageScale(.small)
                Text(rating.formatted(.number.precision(.fractionLength(0))) + "%").fontWeight(.semibold).monospacedDigit()
            }.foregroundStyle(Theme.highlight).fixedSize().accessibilityElement(children: .ignore).accessibilityLabel(L("\(rating.formatted(.number.precision(.fractionLength(0)))) percent"))
        }
    }
}

private struct MangaBakaSimilarCell: View {
    @EnvironmentObject private var account: MangaBakaStore
    @StateObject private var details = MangaBakaCardDetails()
    let series: MangaBakaSeries
    let why: String?
    var body: some View {
        let series = details.complete(self.series)
        VStack(alignment: .leading, spacing: 4) {
            Color.clear.aspectRatio(2 / 3, contentMode: .fit).overlay {
                ArtworkImage(url: series.coverURL, pointSize: 180) { $0.resizable().scaledToFill() } placeholder: {
                    ZStack { Theme.surface; Image(systemName: "book.closed").font(.title2).foregroundStyle(.tertiary) }
                }
            }.clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous)).padding(.bottom, 3)
            Text(series.displayTitle).font(.subheadline.weight(.semibold)).lineLimit(2).multilineTextAlignment(.leading)
            HStack(spacing: 7) {
                MangaBakaScore(series: series)
                if let why { Text(why).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8) }
            }.font(.footnote)
        }.frame(maxWidth: .infinity, alignment: .topLeading).contentShape(Rectangle()).accessibilityElement(children: .combine)
            .onAppear { account.needDetails(self.series) }
    }
}
