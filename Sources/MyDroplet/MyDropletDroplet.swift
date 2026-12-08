import Combine
import AppKit
import DroppyKit
import Foundation
import SwiftUI

@objc(MyDropletPrincipal)
public final class MyDropletPrincipal: NSObject, DropletPrincipal {
    public override init() { super.init() }
    @MainActor public func makeDroplet() -> AnyObject { MyDropletDroplet() }
}

private struct Match: Identifiable, Decodable, Sendable {
    let id: String
    let kickoff: Date?
    let homeID: String
    let awayID: String
    var leagueID: String
    let home: String
    let away: String
    let homeAbbreviation: String
    let awayAbbreviation: String
    let homeLogo: String?
    let awayLogo: String?
    let homeScore: String
    let awayScore: String
    let phase: String
    let status: String
    var competition: String

    enum CodingKeys: String, CodingKey { case id, date, competitions }
    private enum CompetitionKeys: String, CodingKey { case competitors, status, altGameNote }
    private enum CompetitorKeys: String, CodingKey { case id, homeAway, score, team }
    private enum TeamKeys: String, CodingKey { case id, abbreviation, shortDisplayName, displayName, logo }
    private enum StatusKeys: String, CodingKey { case type, displayClock }
    private enum TypeKeys: String, CodingKey { case state, shortDetail, detail, completed }

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: CodingKeys.self)
        id = try root.decode(String.self, forKey: .id)
        let dateText = try root.decodeIfPresent(String.self, forKey: .date)
        kickoff = dateText.flatMap { ISO8601DateFormatter().date(from: $0) }

        var competitions = try root.nestedUnkeyedContainer(forKey: .competitions)
        let competitionContainer = try competitions.nestedContainer(keyedBy: CompetitionKeys.self)
        var competitors = try competitionContainer.nestedUnkeyedContainer(forKey: .competitors)
        var homeID = "home", awayID = "away"
        var homeName = "Home", awayName = "Away"
        var homeShort = "HOME", awayShort = "AWAY"
        var homeLogo: String?, awayLogo: String?
        var homeScore = "–", awayScore = "–"

        while !competitors.isAtEnd {
            let item = try competitors.nestedContainer(keyedBy: CompetitorKeys.self)
            let side = try item.decode(String.self, forKey: .homeAway)
            let score = try item.decodeIfPresent(String.self, forKey: .score) ?? "–"
            let team = try item.nestedContainer(keyedBy: TeamKeys.self, forKey: .team)
            let teamID = try team.decodeIfPresent(String.self, forKey: .id)
                ?? item.decodeIfPresent(String.self, forKey: .id) ?? side
            let name = try team.decodeIfPresent(String.self, forKey: .shortDisplayName)
                ?? team.decode(String.self, forKey: .displayName)
            let abbreviation = try team.decodeIfPresent(String.self, forKey: .abbreviation) ?? name
            let logo = try team.decodeIfPresent(String.self, forKey: .logo)
            if side == "home" {
                homeID = teamID; homeName = name; homeShort = abbreviation
                homeLogo = logo; homeScore = score
            } else {
                awayID = teamID; awayName = name; awayShort = abbreviation
                awayLogo = logo; awayScore = score
            }
        }

        self.homeID = homeID; self.awayID = awayID
        leagueID = "eng.1"
        home = homeName; away = awayName
        homeAbbreviation = homeShort; awayAbbreviation = awayShort
        self.homeLogo = homeLogo; self.awayLogo = awayLogo
        self.homeScore = homeScore; self.awayScore = awayScore

        let statusContainer = try competitionContainer.nestedContainer(keyedBy: StatusKeys.self, forKey: .status)
        let clock = try statusContainer.decodeIfPresent(String.self, forKey: .displayClock) ?? ""
        let type = try statusContainer.nestedContainer(keyedBy: TypeKeys.self, forKey: .type)
        phase = try type.decode(String.self, forKey: .state)
        let detail = try type.decodeIfPresent(String.self, forKey: .shortDetail)
            ?? type.decodeIfPresent(String.self, forKey: .detail) ?? ""
        status = phase == "in" ? (clock.isEmpty ? "Live" : clock) : detail
        competition = try competitionContainer.decodeIfPresent(String.self, forKey: .altGameNote)
            ?? "Football"
    }

    var isLive: Bool { phase == "in" }
    var isComplete: Bool { phase == "post" || phase == "completed" }
    var kickoffLabel: String {
        guard let kickoff else { return status }
        return kickoff.formatted(date: .omitted, time: .shortened)
    }
    var statusLabel: String { phase == "in" ? "LIVE · \(status)" : (phase == "pre" ? kickoffLabel : status) }
}

private struct Scoreboard: Decodable, Sendable { let events: [Match] }
private struct League: Sendable {
    let id: String
    let name: String
}

private struct MatchDetails: Decodable, Sendable {
    let rosters: [TeamRoster]?
    let boxscore: Boxscore?
    let videos: [MatchVideo]?

    struct TeamRoster: Decodable, Sendable {
        let homeAway: String
        let formation: String?
        let team: Team
        let roster: [Player]
    }
    struct Team: Decodable, Sendable { let displayName: String }
    struct Player: Decodable, Sendable {
        let athlete: Athlete
        let position: Position?
        let starter: Bool?
        let jersey: String?
    }
    struct Athlete: Decodable, Sendable { let displayName: String }
    struct Position: Decodable, Sendable { let displayName: String }
    struct Boxscore: Decodable, Sendable { let teams: [TeamStats] }
    struct TeamStats: Decodable, Sendable {
        let homeAway: String
        let statistics: [Statistic]
    }
    struct Statistic: Decodable, Sendable {
        let label: String
        let displayValue: String
    }
    struct MatchVideo: Decodable, Sendable {
        let headline: String
        let links: Links?
        struct Links: Decodable, Sendable { let web: WebLink? }
        struct WebLink: Decodable, Sendable { let href: String? }
    }
}

@MainActor
public final class MyDropletDroplet: NSObject, ObservableObject, Droplet {
    public nonisolated static let id: DropletID = "football-scores"

    private let leagues = [
        League(id: "eng.1", name: "Premier League"),
        League(id: "esp.1", name: "La Liga"),
        League(id: "ger.1", name: "Bundesliga"),
        League(id: "ita.1", name: "Serie A"),
        League(id: "fra.1", name: "Ligue 1"),
        League(id: "ksa.1", name: "Saudi Pro League"),
        League(id: "uefa.champions", name: "UEFA Champions League")
    ]

    private var host: DropletHost?
    private var preferences: UserDefaults?
    private var activityMonitor: Task<Void, Never>?
    private var scheduledFavorites: [String: Match] = [:]
    private var activityMatches: [Match] = []
    private var isActivityLoading = false
    private let activitySubject = CurrentValueSubject<LiveActivityState?, Never>(nil)

    @Published fileprivate var matches: [Match] = []
    @Published fileprivate var favoriteTeamIDs: Set<String> = []
    @Published fileprivate var dayOffset = 0
    fileprivate let pitchLogoData = FootballPitchArtwork.data
    @Published private(set) var lastUpdated: Date?
    @Published private(set) var isLoading = false
    @Published private(set) var loadFailed = false
    @Published fileprivate private(set) var selectedMatch: Match?
    @Published fileprivate private(set) var matchDetails: MatchDetails?
    @Published fileprivate private(set) var detailLoading = false

    public var liveActivityState: AnyPublisher<LiveActivityState?, Never> {
        activitySubject.eraseToAnyPublisher()
    }

    public func activate(host: DropletHost) throws {
        self.host = host
        preferences = host.preferences.userDefaults
        favoriteTeamIDs = Set(preferences?.stringArray(forKey: "favoriteTeamIDs") ?? [])
        dayOffset = preferences?.integer(forKey: "scoreboardDayOffset") ?? 0
        host.log.info("Football Scores activated")
        startActivityMonitorIfNeeded()
    }

    public func deactivate() {
        activityMonitor?.cancel()
        activityMonitor = nil
        activitySubject.send(nil)
        preferences = nil
        host = nil
    }


    func moveDay(by amount: Int) {
        dayOffset = min(max(dayOffset + amount, -3650), 3650)
        preferences?.set(dayOffset, forKey: "scoreboardDayOffset")
    }

    var dayLabel: String {
        switch dayOffset {
        case -1: return "Yesterday"
        case 0: return "Today"
        case 1: return "Tomorrow"
        case 2: return "In 2 days"
        default:
            return selectedDate.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
        }
    }

    func isFavorite(_ teamID: String) -> Bool { favoriteTeamIDs.contains(teamID) }

    func prediction(for matchID: String) -> String? {
        preferences?.string(forKey: "prediction_\(matchID)")
    }

    func setPrediction(_ value: String, for matchID: String) {
        preferences?.set(value, forKey: "prediction_\(matchID)")
    }

    fileprivate func openMatch(_ match: Match) {
        selectedMatch = match
        matchDetails = nil
        detailLoading = true
        host?.notchSurface.presentExpandedSurface(
            ExpandedSurfacePresentationRequest(surfaceID: "match-detail", opensShelf: true)
        )
    }

    func closeMatchDetails() {
        host?.notchSurface.dismissExpandedSurface("match-detail")
    }

    fileprivate func refreshMatchDetails(for match: Match) async {
        let showLoading = matchDetails == nil
        if showLoading { detailLoading = true }
        defer { if showLoading { detailLoading = false } }
        let match = await fetchLatestMatch(match) ?? match
        if selectedMatch?.id == match.id { selectedMatch = match }
        guard var parts = URLComponents(string: "https://site.api.espn.com/apis/site/v2/sports/soccer/\(match.leagueID)/summary") else { return }
        parts.queryItems = [URLQueryItem(name: "event", value: match.id)]
        guard let url = parts.url else { return }
        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            guard let response = response as? HTTPURLResponse,
                  (200..<300).contains(response.statusCode) else { return }
            matchDetails = try JSONDecoder().decode(MatchDetails.self, from: data)
        } catch { if matchDetails == nil { matchDetails = nil } }
    }

    private func fetchLatestMatch(_ match: Match) async -> Match? {
        let offset = dayOffset(for: match.kickoff) ?? dayOffset
        let date = dateParameter(for: offset)
        guard var parts = URLComponents(string: "https://site.api.espn.com/apis/site/v2/sports/soccer/\(match.leagueID)/scoreboard") else { return nil }
        parts.queryItems = [URLQueryItem(name: "dates", value: date), URLQueryItem(name: "limit", value: "500")]
        guard let url = parts.url else { return nil }
        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            guard let response = response as? HTTPURLResponse,
                  (200..<300).contains(response.statusCode) else { return nil }
            var events = try JSONDecoder().decode(Scoreboard.self, from: data).events
            for index in events.indices {
                events[index].leagueID = match.leagueID
                events[index].competition = match.competition
            }
            return events.first { $0.id == match.id }
        } catch { return nil }
    }

    func toggleFavorite(_ teamID: String) {
        if favoriteTeamIDs.contains(teamID) {
            favoriteTeamIDs.remove(teamID)
        } else {
            favoriteTeamIDs.insert(teamID)
        }
        preferences?.set(Array(favoriteTeamIDs), forKey: "favoriteTeamIDs")
        updateScheduledFavorites(from: matches)
        publishLiveActivity()
        startActivityMonitorIfNeeded()
    }

    func refreshVisibleDay() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        let result = await fetchDay(dayOffset)
        matches = sortForViewing(result.matches)
        lastUpdated = .now
        loadFailed = result.successfulLeagues == 0
        updateScheduledFavorites(from: result.matches)
        if dayOffset == 0 {
            activityMatches = result.matches
            publishLiveActivity()
        }
        startActivityMonitorIfNeeded()
    }

    private var selectedDate: Date {
        Calendar.current.date(byAdding: .day, value: dayOffset, to: .now) ?? .now
    }

    private func dateParameter(for offset: Int) -> String {
        let date = Calendar.current.date(byAdding: .day, value: offset, to: .now) ?? .now
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d%02d%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    private func fetchDay(_ offset: Int) async -> (matches: [Match], successfulLeagues: Int) {
        let date = dateParameter(for: offset)
        var events: [Match] = []
        var successful = 0
        await withTaskGroup(of: (Bool, [Match]).self) { group in
            for league in leagues {
                group.addTask {
                    guard var parts = URLComponents(string: "https://site.api.espn.com/apis/site/v2/sports/soccer/\(league.id)/scoreboard") else {
                        return (false, [])
                    }
                    parts.queryItems = [
                        URLQueryItem(name: "dates", value: date),
                        URLQueryItem(name: "limit", value: "500")
                    ]
                    guard let url = parts.url else { return (false, []) }
                    do {
                        let (data, response) = try await URLSession.shared.data(from: url)
                        guard let response = response as? HTTPURLResponse,
                              (200..<300).contains(response.statusCode) else { return (false, []) }
                        var events = try JSONDecoder().decode(Scoreboard.self, from: data).events
                        for index in events.indices {
                            events[index].competition = league.name
                            events[index].leagueID = league.id
                        }
                        return (true, events)
                    } catch {
                        return (false, [])
                    }
                }
            }
            for await (succeeded, results) in group {
                if succeeded { successful += 1 }
                events.append(contentsOf: results)
            }
        }
        let unique = Dictionary(events.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return (Array(unique.values).sorted(by: kickoffOrder), successful)
    }

    private func sortForViewing(_ events: [Match]) -> [Match] {
        events.sorted { left, right in
            if left.isLive != right.isLive { return left.isLive }
            let leftFavorite = favoriteTeamIDs.contains(left.homeID) || favoriteTeamIDs.contains(left.awayID)
            let rightFavorite = favoriteTeamIDs.contains(right.homeID) || favoriteTeamIDs.contains(right.awayID)
            if leftFavorite != rightFavorite { return leftFavorite }
            return kickoffOrder(left, right)
        }
    }

    private func updateScheduledFavorites(from events: [Match]) {
        let now = Date.now
        scheduledFavorites = scheduledFavorites.filter { _, match in
            guard !match.isComplete else { return false }
            return match.kickoff.map { $0 > now.addingTimeInterval(-4 * 60 * 60) } ?? true
        }
        for match in events where !match.isComplete && match.kickoff.map({ $0 > now }) == true {
            if favoriteTeamIDs.contains(match.homeID) || favoriteTeamIDs.contains(match.awayID) {
                scheduledFavorites[match.id] = match
            }
        }
        if favoriteTeamIDs.isEmpty { scheduledFavorites.removeAll() }
    }

    private var activeLiveMatch: Match? {
        activityMatches
            .filter { $0.isLive && (favoriteTeamIDs.contains($0.homeID) || favoriteTeamIDs.contains($0.awayID)) }
            .sorted(by: kickoffOrder)
            .first
    }

    private var nextFavoriteMatch: Match? {
        scheduledFavorites.values
            .filter { !$0.isComplete }
            .sorted { ($0.kickoff ?? .distantFuture) < ($1.kickoff ?? .distantFuture) }
            .first
    }

    private func publishLiveActivity() {
        guard let match = activeLiveMatch else {
            activitySubject.send(nil)
            return
        }
        let title = "\(match.home) \(match.homeScore)–\(match.awayScore) \(match.away)"
        let value = "Live, \(match.status)"
        activitySubject.send(LiveActivityState(
            priority: .status,
            accessibilityTitle: title,
            accessibilityValue: { value }
        ))
    }

    private func startActivityMonitorIfNeeded() {
        guard !favoriteTeamIDs.isEmpty else {
            activityMonitor?.cancel()
            activityMonitor = nil
            activityMatches = []
            activitySubject.send(nil)
            return
        }
        guard activityMonitor == nil else { return }
        activityMonitor = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.refreshFavoriteFixtures()
                let next = self.nextFavoriteMatch
                let nearKickoff = next?.kickoff.map { $0.timeIntervalSinceNow <= 60 * 60 } ?? false
                let wait: Duration = (self.activeLiveMatch != nil || nearKickoff) ? .seconds(30) : .seconds(300)
                try? await Task.sleep(for: wait)
            }
        }
    }

    private func refreshFavoriteFixtures() async {
        guard !isActivityLoading, !favoriteTeamIDs.isEmpty else { return }
        isActivityLoading = true
        defer { isActivityLoading = false }

        let targetOffset: Int
        if activeLiveMatch != nil {
            targetOffset = dayOffset(for: activeLiveMatch?.kickoff) ?? 0
        } else if let next = nextFavoriteMatch {
            targetOffset = dayOffset(for: next.kickoff) ?? 0
        } else {
            targetOffset = 0
        }

        let result = await fetchDay(targetOffset)
        activityMatches = result.matches
        updateScheduledFavorites(from: result.matches)
        if targetOffset == dayOffset {
            matches = sortForViewing(result.matches)
            lastUpdated = .now
            loadFailed = result.successfulLeagues == 0
        }
        publishLiveActivity()
    }

    private func dayOffset(for date: Date?) -> Int? {
        guard let date else { return nil }
        return Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: .now), to: Calendar.current.startOfDay(for: date)).day
    }

    func makeWing(home: Bool, context: CompactLiveActivityContext) -> AnyView {
        guard let match = activeLiveMatch else { return AnyView(EmptyView()) }
        return AnyView(
            LiveScoreWing(
                logoURL: home ? match.homeLogo : match.awayLogo,
                initials: home ? match.homeAbbreviation : match.awayAbbreviation,
                score: home ? match.homeScore : match.awayScore,
                home: home,
                slotSize: context.slotSize
            )
        )
    }
}

private func kickoffOrder(_ left: Match, _ right: Match) -> Bool {
    (left.kickoff ?? .distantFuture) < (right.kickoff ?? .distantFuture)
}

extension MyDropletDroplet: ShelfWidgetCompositionProviding {
    public var widgetDescriptors: [ShelfWidgetDescriptor] {
        [ShelfWidgetDescriptor(
            id: "football-scores",
            title: "Football Scores",
            systemImage: "soccerball",
            layoutTraits: ShelfWidgetLayoutTraits(
                single: ShelfWidgetModeSize(width: 420, contentHeight: 164),
                split: ShelfWidgetModeSize(width: 230, contentHeight: 82),
                header: .standard
            ),
            searchKeywords: ["football", "soccer", "scores", "favorites", "fixtures", "matchday"]
        )]
    }

    public func makeWidgetContent(_ id: ShelfWidgetID, layout: ShelfWidgetLayout) -> AnyView {
        AnyView(FootballScoresWidget(droplet: self))
    }

    public func makeWidgetSettingsPopover(_ id: ShelfWidgetID) -> AnyView? { nil }
}

extension MyDropletDroplet: ExpandedSurfaceProviding, ExpandedSurfaceHosting {
    public var expandedSurfaceProvider: (any ExpandedSurfaceProviding)? { self }

    public var expandedSurfaces: [ExpandedSurfaceDescriptor] {
        [ExpandedSurfaceDescriptor(
            id: "match-detail",
            title: "Match details",
            systemImage: "soccerball",
            suppresses: [.shelfWidgets]
        )]
    }

    public func makeExpandedSurfaceView(_ id: ExpandedSurfaceID, context: ExpandedSurfaceContext) -> AnyView {
        AnyView(MatchDetailSurface(droplet: self, context: context))
    }

    public func expandedSurfaceSize(_ id: ExpandedSurfaceID, fitting proposal: ExpandedSurfaceSizeProposal) -> CGSize? {
        CGSize(width: proposal.standardSize.width, height: min(proposal.maximumSize.height, 390))
    }
}

extension MyDropletDroplet: LiveActivityProviding {
    public func makeCompactLeading(context: CompactLiveActivityContext) -> AnyView {
        makeWing(home: true, context: context)
    }

    public func makeCompactTrailing(context: CompactLiveActivityContext) -> AnyView {
        makeWing(home: false, context: context)
    }
}

private struct LiveScoreWing: View {
    let logoURL: String?
    let initials: String
    let score: String
    let home: Bool
    let slotSize: CGSize

    var body: some View {
        HStack(spacing: DroppySpacing.xs) {
            if home {
                TeamLogo(url: logoURL, initials: initials)
            }
            Text(score).monospacedDigit().fontWeight(.semibold)
            if !home {
                TeamLogo(url: logoURL, initials: initials)
            }
        }
        .font(.system(size: DroppyLiveActivityMetrics.labelFontSize, weight: .medium))
        .foregroundStyle(AdaptiveColors.notchSurfacePrimaryText)
        .frame(maxWidth: slotSize.width, maxHeight: slotSize.height)
    }
}

private struct TeamLogo: View {
    let url: String?
    let initials: String

    var body: some View {
        AsyncImage(url: url.flatMap(URL.init(string:))) { phase in
            if let image = phase.image {
                image.resizable().scaledToFit()
            } else {
                Text(String(initials.prefix(3))).font(.system(size: 9, weight: .bold))
            }
        }
        .frame(width: DroppyLiveActivityMetrics.iconSize, height: DroppyLiveActivityMetrics.iconSize)
    }
}

private struct FootballScoresWidget: View {
    @ObservedObject var droplet: MyDropletDroplet
    @Environment(\.dropletWidgetLayout) private var layout

    private var compact: Bool { layout?.isSplit ?? false }
    private var adaptive: Bool { layout?.usesAdaptiveForegrounds ?? false }

    var body: some View {
        DropletWidgetComposition {
            ShelfWidgetScaffold("Football Scores", systemImage: "soccerball") {
                refreshButton
            } content: {
                content
            }
        } split: {
            ShelfWidgetScaffold("Football Scores", systemImage: "soccerball") {
                refreshButton
            } content: {
                content
            }
        }
        .task(id: droplet.dayOffset) {
            await droplet.refreshVisibleDay()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                await droplet.refreshVisibleDay()
            }
        }
    }

    private var refreshButton: some View {
        Button("Refresh scores", systemImage: "arrow.clockwise") {
            Task { await droplet.refreshVisibleDay() }
        }
        .labelStyle(.iconOnly)
        .disabled(droplet.isLoading)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: DroppySpacing.sm) {
            dateControls
            if droplet.matches.isEmpty {
                ShelfWidgetEmptyState(
                    droplet.loadFailed ? "Scores unavailable" : "No matches on this date",
                    systemImage: droplet.loadFailed ? "wifi.exclamationmark" : "soccerball",
                    message: "Browse another day with the arrows."
                )
            } else {
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: DroppySpacing.xs) {
                        ForEach(droplet.matches) { match in matchRow(match) }
                    }
                }
                .scrollIndicators(.hidden)
                .frame(maxHeight: .infinity)
            }
        }
    }

    private var dateControls: some View {
        HStack(spacing: DroppySpacing.xsm) {
            Group {
                if let image = NSImage(data: droplet.pitchLogoData) {
                    Image(nsImage: image).resizable().scaledToFit()
                } else {
                    Image(systemName: "soccerball")
                }
            }
            .frame(width: DroppyWashSize.row, height: DroppyWashSize.row)
            .accessibilityHidden(true)
            Button("Previous day", systemImage: "chevron.left") {
                droplet.moveDay(by: -1)
            }
            .labelStyle(.iconOnly)
            .buttonStyle(DroppyWashCircleButtonStyle(diameter: DroppyWashSize.row, usesAdaptiveForegrounds: adaptive))
            Text(droplet.dayLabel)
                .lineLimit(1)
                .droppyWidgetText(.secondary)
            Spacer(minLength: 0)
            Button("Next day", systemImage: "chevron.right") {
                droplet.moveDay(by: 1)
            }
            .labelStyle(.iconOnly)
            .buttonStyle(DroppyWashCircleButtonStyle(diameter: DroppyWashSize.row, usesAdaptiveForegrounds: adaptive))
        }
    }

    private func matchRow(_ match: Match) -> some View {
        VStack(alignment: .leading, spacing: DroppySpacing.xs) {
            HStack(spacing: DroppySpacing.xsm) {
                favoriteButton(id: match.homeID, name: compact ? match.homeAbbreviation : match.home)
                Button { droplet.openMatch(match) } label: {
                    Text("\(match.homeScore)–\(match.awayScore)")
                        .monospacedDigit()
                        .fontWeight(.semibold)
                        .droppyWidgetText(.body)
                }
                .buttonStyle(.plain)
                favoriteButton(id: match.awayID, name: compact ? match.awayAbbreviation : match.away)
                Spacer(minLength: 0)
                Button("Match details", systemImage: "chevron.right") {
                    droplet.openMatch(match)
                }
                .labelStyle(.iconOnly)
                .buttonStyle(DroppyWashCircleButtonStyle(
                    diameter: DroppyWashSize.row,
                    usesAdaptiveForegrounds: adaptive
                ))
            }
            HStack(spacing: DroppySpacing.xs) {
                Text(match.competition).lineLimit(1).droppyWidgetText(.caption)
                Spacer(minLength: 0)
                Text(match.statusLabel).lineLimit(1).droppyWidgetText(.caption)
            }
        }
    }

    private func favoriteButton(id: String, name: String) -> some View {
        let isFavorite = droplet.isFavorite(id)
        return Button {
            droplet.toggleFavorite(id)
        } label: {
            HStack(spacing: DroppySpacing.xs) {
                Image(systemName: isFavorite ? "star.fill" : "star")
                Text(name).lineLimit(1)
            }
        }
        .buttonStyle(DroppyWashPillButtonStyle(
            height: DroppyWashSize.row,
            tone: isFavorite ? .accent(.yellow) : .neutral,
            usesAdaptiveForegrounds: adaptive
        ))
        .help(isFavorite ? "Remove \(name) from favorites" : "Favorite \(name)")
    }
}

private enum MatchDetailTab: String, CaseIterable, Identifiable {
    case summary = "Summary"
    case lineups = "Lineups"
    case stats = "Stats"
    case highlights = "Highlights"
    var id: String { rawValue }
}

private struct MatchDetailSurface: View {
    @ObservedObject var droplet: MyDropletDroplet
    let context: ExpandedSurfaceContext
    @Environment(\.dropletWidgetLayout) private var layout
    @State private var selectedTab: MatchDetailTab = .summary

    private var match: Match? { droplet.selectedMatch }
    private var details: MatchDetails? { droplet.matchDetails }
    private var adaptive: Bool { layout?.usesAdaptiveForegrounds ?? false }

    var body: some View {
        ExpandedSurfaceBox(context: context) {
            VStack(alignment: .leading, spacing: DroppySpacing.md) {
                header
                if let match {
                    scoreLine(match)
                    tabPicker
                    ScrollView(.vertical) {
                        tabContent(match)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .scrollIndicators(.hidden)
                } else {
                    ShelfWidgetEmptyState("Choose a match", systemImage: "soccerball")
                }
            }
            .padding(.horizontal, DroppySpacing.xl)
            .padding(.vertical, DroppySpacing.md)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .allowsHitTesting(layout?.isInteractive ?? true)
        }
        .task(id: match?.id) {
            guard let match else { return }
            while !Task.isCancelled {
                await droplet.refreshMatchDetails(for: match)
                guard !Task.isCancelled, droplet.selectedMatch?.isComplete != true else { return }
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    private var header: some View {
        HStack {
            Text("Match details")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(AdaptiveColors.notchSurfaceSecondaryText)
            Spacer(minLength: 0)
            Button("Close match details", systemImage: "xmark") {
                droplet.closeMatchDetails()
            }
            .labelStyle(.iconOnly)
            .buttonStyle(DroppyWashCircleButtonStyle(
                diameter: DroppyWashSize.row,
                usesAdaptiveForegrounds: adaptive
            ))
        }
    }

    private func scoreLine(_ match: Match) -> some View {
        HStack(spacing: DroppySpacing.md) {
            VStack(spacing: DroppySpacing.xs) {
                detailCrest(match.homeLogo, initials: match.homeAbbreviation)
                Text(match.home).lineLimit(1).font(.system(size: 12, weight: .medium))
            }
            .frame(maxWidth: .infinity)
            VStack(spacing: DroppySpacing.xs) {
                Text("\(match.homeScore)–\(match.awayScore)")
                    .font(.system(size: 28, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                Text(match.statusLabel)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(match.isLive ? Color.red : AdaptiveColors.notchSurfaceSecondaryText)
            }
            .fixedSize()
            VStack(spacing: DroppySpacing.xs) {
                detailCrest(match.awayLogo, initials: match.awayAbbreviation)
                Text(match.away).lineLimit(1).font(.system(size: 12, weight: .medium))
            }
            .frame(maxWidth: .infinity)
        }
        .foregroundStyle(AdaptiveColors.notchSurfacePrimaryText)
        .padding(DroppySpacing.md)
        .background(AdaptiveColors.notchSurfaceCardFill, in: RoundedRectangle(cornerRadius: DroppyRadius.large, style: .continuous))
    }

    private func detailCrest(_ urlText: String?, initials: String) -> some View {
        AsyncImage(url: urlText.flatMap(URL.init(string:))) { phase in
            if let image = phase.image {
                image.resizable().scaledToFit()
            } else {
                Text(String(initials.prefix(3)))
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(AdaptiveColors.notchSurfacePrimaryText)
            }
        }
        .frame(width: 34, height: 34)
    }

    private var tabPicker: some View {
        HStack(spacing: DroppySpacing.xs) {
            ForEach(MatchDetailTab.allCases) { tab in
                Button(tab.rawValue) { selectedTab = tab }
                    .buttonStyle(DroppyWashPillButtonStyle(
                        height: DroppyWashSize.row,
                        tone: selectedTab == tab ? .accent(.yellow) : .neutral,
                        usesAdaptiveForegrounds: adaptive
                    ))
            }
        }
    }

    @ViewBuilder
    private func tabContent(_ match: Match) -> some View {
        switch selectedTab {
        case .summary:
            VStack(alignment: .leading, spacing: DroppySpacing.md) {
                Text(match.competition).font(.system(size: 12, weight: .medium))
                    .foregroundStyle(AdaptiveColors.notchSurfaceSecondaryText)
                predictionPicker(match)
                if droplet.detailLoading {
                    ProgressView("Loading match information")
                } else if details == nil {
                    Text("Match information is not available right now.")
                        .font(.system(size: 12))
                        .foregroundStyle(AdaptiveColors.notchSurfaceSecondaryText)
                } else {
                    Text(match.isComplete ? "Full time" : (match.isLive ? "Match in progress" : "Kickoff \(match.kickoffLabel)"))
                        .font(.system(size: 13, weight: .medium))
                }
            }
            .padding(.vertical, DroppySpacing.sm)
        case .lineups:
            if droplet.detailLoading {
                ProgressView("Loading lineups")
            } else if let rosters = details?.rosters, !rosters.isEmpty {
                VStack(alignment: .leading, spacing: DroppySpacing.md) {
                    ForEach(rosters, id: \.homeAway) { team in
                        VStack(alignment: .leading, spacing: DroppySpacing.xs) {
                            HStack {
                                Text(team.team.displayName).font(.system(size: 13, weight: .semibold))
                                Spacer()
                                if let formation = team.formation {
                                    Text(formation).font(.system(size: 11, weight: .medium, design: .monospaced))
                                }
                            }
                            ForEach(Array(team.roster.enumerated()), id: \.offset) { _, player in
                                HStack(spacing: DroppySpacing.sm) {
                                    Text(player.jersey ?? "–").monospacedDigit()
                                        .foregroundStyle(AdaptiveColors.notchSurfaceSecondaryText)
                                        .frame(width: 26, alignment: .trailing)
                                    Text(player.athlete.displayName)
                                    Spacer(minLength: DroppySpacing.sm)
                                    Text(player.position?.displayName ?? (player.starter == true ? "Starter" : "Substitute"))
                                        .foregroundStyle(AdaptiveColors.notchSurfaceSecondaryText)
                                }
                                .font(.system(size: 11))
                            }
                        }
                        .padding(DroppySpacing.md)
                        .background(AdaptiveColors.notchSurfaceCardFill, in: RoundedRectangle(cornerRadius: DroppyRadius.medium, style: .continuous))
                    }
                }
            } else {
                emptyDetail("Lineups will appear when the match data provider publishes them.", symbol: "person.3")
            }
        case .stats:
            if droplet.detailLoading {
                ProgressView("Loading match stats")
            } else if let teams = details?.boxscore?.teams, !teams.isEmpty {
                statsView(teams)
            } else {
                emptyDetail("Match stats are not available yet.", symbol: "chart.bar")
            }
        case .highlights:
            let videos = (details?.videos ?? []).filter {
                $0.headline.localizedCaseInsensitiveContains("highlight")
                    || $0.headline.localizedCaseInsensitiveContains("goal")
            }
            if !match.isComplete {
                emptyDetail("Highlights can appear after full time.", symbol: "play.rectangle")
            } else if videos.isEmpty {
                emptyDetail("No highlights have been posted for this match yet.", symbol: "play.rectangle")
            } else {
                VStack(alignment: .leading, spacing: DroppySpacing.sm) {
                    ForEach(Array(videos.enumerated()), id: \.offset) { _, video in
                        if let text = video.links?.web?.href, let url = URL(string: text) {
                            Link(destination: url) {
                                HStack(spacing: DroppySpacing.sm) {
                                    Image(systemName: "play.fill")
                                    Text(video.headline).lineLimit(2)
                                    Spacer(minLength: 0)
                                    Image(systemName: "arrow.up.right")
                                }
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(AdaptiveColors.notchSurfacePrimaryText)
                                .padding(DroppySpacing.md)
                                .background(AdaptiveColors.notchSurfaceCardFill, in: RoundedRectangle(cornerRadius: DroppyRadius.medium, style: .continuous))
                            }
                        }
                    }
                }
            }
        }
    }

    private func predictionPicker(_ match: Match) -> some View {
        VStack(alignment: .leading, spacing: DroppySpacing.sm) {
            Text("Your prediction").font(.system(size: 13, weight: .semibold))
            HStack(spacing: DroppySpacing.xs) {
                predictionButton("1", label: match.homeAbbreviation, match: match)
                predictionButton("X", label: "Draw", match: match)
                predictionButton("2", label: match.awayAbbreviation, match: match)
            }
            if let pick = droplet.prediction(for: match.id) {
                Text("Saved pick: \(pick)").font(.system(size: 11))
                    .foregroundStyle(AdaptiveColors.notchSurfaceSecondaryText)
            }
        }
        .padding(DroppySpacing.md)
        .background(AdaptiveColors.notchSurfaceCardFill, in: RoundedRectangle(cornerRadius: DroppyRadius.medium, style: .continuous))
    }

    private func predictionButton(_ value: String, label: String, match: Match) -> some View {
        Button(label) { droplet.setPrediction(value, for: match.id) }
            .buttonStyle(DroppyWashPillButtonStyle(
                height: DroppyWashSize.row,
                tone: droplet.prediction(for: match.id) == value ? .accent(.yellow) : .neutral,
                usesAdaptiveForegrounds: adaptive
            ))
    }

    private func statsView(_ teams: [MatchDetails.TeamStats]) -> some View {
        let home = teams.first { $0.homeAway == "home" }
        let away = teams.first { $0.homeAway == "away" }
        let homeValues = Dictionary((home?.statistics ?? []).map { ($0.label, $0.displayValue) }, uniquingKeysWith: { first, _ in first })
        let awayValues = Dictionary((away?.statistics ?? []).map { ($0.label, $0.displayValue) }, uniquingKeysWith: { first, _ in first })
        let labels = (home?.statistics ?? []).map(\.label)
        return VStack(alignment: .leading, spacing: DroppySpacing.xs) {
            HStack {
                Text(match?.home ?? "Home")
                Spacer()
                Text(match?.away ?? "Away")
            }
            .font(.system(size: 11, weight: .semibold))
            ForEach(labels, id: \.self) { label in
                HStack {
                    Text(homeValues[label] ?? "–").monospacedDigit().frame(width: 50, alignment: .leading)
                    Spacer()
                    Text(label).foregroundStyle(AdaptiveColors.notchSurfaceSecondaryText)
                    Spacer()
                    Text(awayValues[label] ?? "–").monospacedDigit().frame(width: 50, alignment: .trailing)
                }
                .font(.system(size: 11))
                .padding(.vertical, DroppySpacing.xs)
            }
        }
        .padding(DroppySpacing.md)
        .background(AdaptiveColors.notchSurfaceCardFill, in: RoundedRectangle(cornerRadius: DroppyRadius.medium, style: .continuous))
    }

    private func emptyDetail(_ message: String, symbol: String) -> some View {
        ShelfWidgetEmptyState(message, systemImage: symbol)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, DroppySpacing.md)
    }
}
