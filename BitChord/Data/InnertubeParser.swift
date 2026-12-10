import Foundation

enum InnertubeParser {
    // MARK: - Home

    static func parseHome(_ root: [String: Any]) -> HomeFeed {
        var shelves: [HomeShelf] = []
        let carousels = collectRenderers(root, named: "musicCarouselShelfRenderer")
        for carousel in carousels {
            if let shelf = parseCarouselShelf(carousel) {
                shelves.append(shelf)
            }
        }
        let continuation = findContinuation(root)
        return HomeFeed(shelves: shelves, continuation: continuation)
    }

    private static func parseCarouselShelf(_ shelf: [String: Any]) -> HomeShelf? {
        let header = (shelf["header"] as? [String: Any])?["musicCarouselShelfBasicHeaderRenderer"] as? [String: Any]
        let title = runsText(header?["title"]) ?? ""
        let subtitle = runsText(header?["strapline"]) ?? ""
        let moreEndpoint = ((header?["moreContentButton"] as? [String: Any])?["buttonRenderer"] as? [String: Any])?["navigationEndpoint"] as? [String: Any]
        let moreBrowse = (moreEndpoint?["browseEndpoint"] as? [String: Any])?["browseId"] as? String
        let moreParams = (moreEndpoint?["browseEndpoint"] as? [String: Any])?["params"] as? String

        let contents = shelf["contents"] as? [[String: Any]] ?? []
        var items: [ShelfItem] = []
        var fromList = false
        for entry in contents {
            if let twoRow = entry["musicTwoRowItemRenderer"] as? [String: Any],
               let item = parseTwoRowItem(twoRow) {
                items.append(item)
            } else if let row = entry["musicResponsiveListItemRenderer"] as? [String: Any],
                      let song = parseResponsiveSong(row) {
                fromList = true
                items.append(ShelfItem(
                    title: song.title,
                    subtitle: song.artist,
                    thumbnailUrl: song.thumbnailUrl,
                    videoId: song.videoId,
                    browseId: nil,
                    isVideo: song.isVideo
                ))
            }
        }
        guard !items.isEmpty else { return nil }
        let layout: ShelfLayout = fromList ? .list : (items.filter(\.isVideo).count * 2 > items.count ? .video : .cards)
        return HomeShelf(title: title, items: items, subtitle: subtitle, moreBrowseId: moreBrowse, moreParams: moreParams, layout: layout)
    }

    // MARK: - Moods & Genres

    static func parseMoodAndGenres(_ root: [String: Any]) -> [MoodGenreSection] {
        var sections: [MoodGenreSection] = []
        for grid in collectRenderers(root, named: "gridRenderer") {
            let title = runsText((grid["header"] as? [String: Any])?["gridHeaderRenderer"] as? [String: Any] ?? [:], key: "title") ?? "Moods & Genres"
            let items = (grid["items"] as? [[String: Any]] ?? []).compactMap { entry -> MoodGenre? in
                guard let btn = entry["musicNavigationButtonRenderer"] as? [String: Any],
                      let label = runsText(btn["buttonText"]),
                      let click = btn["clickCommand"] as? [String: Any],
                      let browse = click["browseEndpoint"] as? [String: Any],
                      let browseId = browse["browseId"] as? String else { return nil }
                let params = browse["params"] as? String
                let stripe = ((btn["solid"] as? [String: Any])?["leftStripeColor"] as? NSNumber)?.int64Value
                return MoodGenre(title: label, browseId: browseId, params: params, thumbnailUrl: nil, stripeColor: stripe)
            }
            if !items.isEmpty {
                sections.append(MoodGenreSection(title: title, items: items))
            }
        }
        return sections
    }

    // MARK: - Search

    static func parseSearch(_ root: [String: Any]) -> (rows: [SearchResult], continuation: String?) {
        var results: [SearchResult] = []
        for card in collectRenderers(root, named: "musicCardShelfRenderer") {
            if let song = parseCardShelfSong(card) {
                results.append(.topTrack(song))
            } else if let browse = parseCardShelfBrowse(card) {
                results.append(.browse(browse))
            }
        }
        for row in collectRenderers(root, named: "musicResponsiveListItemRenderer") {
            if let song = parseResponsiveSong(row) {
                results.append(.track(song))
            } else if let browse = parseBrowseItem(row) {
                results.append(.browse(browse))
            }
        }
        return (results, findContinuation(root))
    }

    static func parseSearchSuggestions(_ root: [String: Any]) -> [String] {
        collectRenderers(root, named: "searchSuggestionRenderer").compactMap { renderer in
            runsText(renderer["suggestion"])
        }
    }

    // MARK: - Browse / Detail / Artist

    static func parseDetailPage(_ root: [String: Any], browseId: String) -> DetailPage {
        let header = collectRenderers(root, named: "musicResponsiveHeaderRenderer").first
            ?? collectRenderers(root, named: "musicDetailHeaderRenderer").first
            ?? collectRenderers(root, named: "musicVisualHeaderRenderer").first

        let title = runsText(header?["title"]) ?? ""
        let subtitle = runsText(header?["subtitle"]) ?? runsText(header?["secondSubtitle"]) ?? ""
        let thumb = extractThumbnail(header?["thumbnail"] ?? header?["foregroundThumbnail"])
        let desc = runsText(header?["description"])

        var songs: [Song] = []
        for row in collectRenderers(root, named: "musicResponsiveListItemRenderer") {
            if var song = parseResponsiveSong(row) {
                if song.thumbnailUrl == nil || song.thumbnailUrl?.isEmpty == true {
                    song.thumbnailUrl = thumb
                }
                songs.append(song)
            }
        }

        let sections = collectRenderers(root, named: "musicCarouselShelfRenderer").compactMap { parseCarouselShelf($0) }
        let type: BrowseType
        if browseId.hasPrefix("MPRE") || browseId.hasPrefix("OLAK") {
            type = .album
        } else if browseId.hasPrefix("UC") {
            type = .artist
        } else if browseId.hasPrefix("VL") || browseId.hasPrefix("PL") || browseId == "LM" {
            type = .playlist
        } else {
            type = .other
        }

        let subState = parseSubscriptionState(root, fallbackChannelId: type == .artist ? browseId : nil)
        let libState = parseLibraryState(root)

        return DetailPage(
            browseId: browseId,
            title: title,
            subtitle: subtitle,
            thumbnailUrl: thumb,
            songs: songs,
            type: type,
            continuation: findContinuation(root),
            sections: sections,
            suggestedSongs: [],
            library: libState,
            description: desc,
            subscriberCountText: nil,
            monthlyListenerCount: nil,
            subscription: subState
        )
    }

    static func parseLibraryPage(_ root: [String: Any]) -> LibraryPage {
        var shelves: [HomeShelf] = []
        var items: [ShelfItem] = []
        for twoRow in collectRenderers(root, named: "musicTwoRowItemRenderer") {
            if let item = parseTwoRowItem(twoRow) {
                items.append(item)
            }
        }
        if !items.isEmpty {
            shelves.append(HomeShelf(title: "Your Library", items: items, layout: .cards))
        }
        let songs = collectRenderers(root, named: "musicResponsiveListItemRenderer").compactMap { parseResponsiveSong($0) }
        return LibraryPage(likedSongs: [], librarySongs: songs, shelves: shelves)
    }

    // MARK: - Watch Queue (next)

    static func parseWatchQueue(_ root: [String: Any]) -> [Song] {
        var songs: [Song] = []
        for panel in collectRenderers(root, named: "playlistPanelVideoRenderer") {
            guard let videoId = panel["videoId"] as? String else { continue }
            let title = runsText(panel["title"]) ?? ""
            let longByline = panel["longBylineText"] as? [String: Any]
            let shortByline = panel["shortBylineText"] as? [String: Any]
            let byline = longByline ?? shortByline
            let artistRefs = extractArtists(from: byline)
            let artistText = artistRefs.map(\.name).joined(separator: ", ")
            let duration = runsText(panel["lengthText"])
            let thumb = extractThumbnail(panel["thumbnail"])
            let album = extractAlbum(from: byline)

            songs.append(Song(
                videoId: videoId,
                title: title,
                artist: artistText.isEmpty ? (runsText(byline) ?? "Unknown") : artistText,
                thumbnailUrl: thumb,
                durationText: duration,
                artistId: artistRefs.first?.browseId,
                artists: artistRefs,
                albumId: album?.browseId,
                albumName: album?.name
            ))
        }
        return songs
    }

    // MARK: - Account

    static func parseAccount(_ root: [String: Any]) -> Account? {
        guard let header = collectRenderers(root, named: "activeAccountHeaderRenderer").first else { return nil }
        let name = runsText(header["accountName"]) ?? "BitChord Listener"
        let email = runsText(header["email"]) ?? ""
        let thumb = extractThumbnail(header["accountPhoto"])
        return Account(name: name, email: email, thumbnailUrl: thumb)
    }

    static func parseAccountChannels(_ root: [String: Any]) -> [AccountChannel] {
        collectRenderers(root, named: "accountItemRenderer").compactMap { item in
            let name = runsText(item["accountName"]) ?? ""
            let subtitle = runsText(item["accountByline"]) ?? ""
            let thumb = extractThumbnail(item["accountPhoto"])
            let selected = (item["isSelected"] as? Bool) ?? false
            let tokens = (item["serviceEndpoint"] as? [String: Any])?["selectActiveIdentityEndpoint"] as? [String: Any]
            let supported = tokens?["supportedTokens"] as? [[String: Any]] ?? []
            var pageId: String?
            var dataSyncId: String?
            for t in supported {
                if let pageToken = t["pageIdToken"] as? [String: Any] {
                    pageId = pageToken["pageId"] as? String
                }
                if let dsToken = t["datasyncIdToken"] as? [String: Any] {
                    dataSyncId = dsToken["datasyncIdToken"] as? String
                }
            }
            return AccountChannel(name: name, subtitle: subtitle, thumbnailUrl: thumb, pageId: pageId, dataSyncId: dataSyncId, activeOnWeb: selected)
        }
    }

    // MARK: - Row Parsers

    private static func parseTwoRowItem(_ renderer: [String: Any]) -> ShelfItem? {
        let title = runsText(renderer["title"]) ?? ""
        let subtitle = runsText(renderer["subtitle"]) ?? ""
        let thumb = extractThumbnail(renderer["thumbnailRenderer"])
        let nav = renderer["navigationEndpoint"] as? [String: Any]
        let watch = nav?["watchEndpoint"] as? [String: Any]
        let browse = nav?["browseEndpoint"] as? [String: Any]
        let videoId = watch?["videoId"] as? String
        let browseId = browse?["browseId"] as? String
        guard videoId != nil || browseId != nil else { return nil }
        let aspect = renderer["aspectRatio"] as? String
        let isVideo = aspect?.contains("16_9") == true
        return ShelfItem(title: title, subtitle: subtitle, thumbnailUrl: thumb, videoId: videoId, browseId: browseId, isVideo: isVideo)
    }

    private static func parseResponsiveSong(_ renderer: [String: Any]) -> Song? {
        let overlayWatch = ((((renderer["overlay"] as? [String: Any])?["musicItemThumbnailOverlayRenderer"] as? [String: Any])?["content"] as? [String: Any])?["musicPlayButtonRenderer"] as? [String: Any])?["playNavigationEndpoint"] as? [String: Any]
        let playlistData = renderer["playlistItemData"] as? [String: Any]
        let videoId = (playlistData?["videoId"] as? String)
            ?? ((overlayWatch?["watchEndpoint"] as? [String: Any])?["videoId"] as? String)
        guard let videoId, !videoId.isEmpty else { return nil }

        let setVideoId = playlistData?["playlistSetVideoId"] as? String
        let cols = renderer["flexColumns"] as? [[String: Any]] ?? []
        let titleRuns = (cols.first?["musicResponsiveListItemFlexColumnRenderer"] as? [String: Any])?["text"]
        let title = runsText(titleRuns) ?? ""
        let subRuns = (cols.dropFirst().first?["musicResponsiveListItemFlexColumnRenderer"] as? [String: Any])?["text"]
        let artists = extractArtists(from: subRuns)
        let album = extractAlbum(from: subRuns)
        let artistName = artists.map(\.name).joined(separator: ", ")
        let duration = extractDuration(from: renderer)
        let thumb = extractThumbnail(renderer["thumbnail"])

        return Song(
            videoId: videoId,
            title: title,
            artist: artistName.isEmpty ? (runsText(subRuns) ?? "") : artistName,
            thumbnailUrl: thumb,
            durationText: duration,
            artistId: artists.first?.browseId,
            artists: artists,
            albumId: album?.browseId,
            albumName: album?.name,
            setVideoId: setVideoId
        )
    }

    private static func parseBrowseItem(_ renderer: [String: Any]) -> BrowseItem? {
        guard let nav = renderer["navigationEndpoint"] as? [String: Any],
              let browse = nav["browseEndpoint"] as? [String: Any],
              let browseId = browse["browseId"] as? String else { return nil }
        let cols = renderer["flexColumns"] as? [[String: Any]] ?? []
        let title = runsText((cols.first?["musicResponsiveListItemFlexColumnRenderer"] as? [String: Any])?["text"]) ?? ""
        let subtitle = runsText((cols.dropFirst().first?["musicResponsiveListItemFlexColumnRenderer"] as? [String: Any])?["text"]) ?? ""
        let thumb = extractThumbnail(renderer["thumbnail"])
        let type: BrowseType
        if browseId.hasPrefix("MPRE") || browseId.hasPrefix("OLAK") { type = .album }
        else if browseId.hasPrefix("UC") { type = .artist }
        else if browseId.hasPrefix("VL") || browseId.hasPrefix("PL") { type = .playlist }
        else { type = .other }
        return BrowseItem(browseId: browseId, title: title, subtitle: subtitle, thumbnailUrl: thumb, type: type)
    }

    private static func parseCardShelfSong(_ card: [String: Any]) -> Song? {
        let onTap = card["onTap"] as? [String: Any]
        guard let videoId = (onTap?["watchEndpoint"] as? [String: Any])?["videoId"] as? String else { return nil }
        let title = runsText(card["title"]) ?? ""
        let subtitle = runsText(card["subtitle"]) ?? ""
        let thumb = extractThumbnail(card["thumbnail"])
        return Song(videoId: videoId, title: title, artist: subtitle, thumbnailUrl: thumb)
    }

    private static func parseCardShelfBrowse(_ card: [String: Any]) -> BrowseItem? {
        let onTap = card["onTap"] as? [String: Any]
        guard let browseId = (onTap?["browseEndpoint"] as? [String: Any])?["browseId"] as? String else { return nil }
        let title = runsText(card["title"]) ?? ""
        let subtitle = runsText(card["subtitle"]) ?? ""
        let thumb = extractThumbnail(card["thumbnail"])
        let type: BrowseType = browseId.hasPrefix("UC") ? .artist : (browseId.hasPrefix("MPRE") ? .album : .playlist)
        return BrowseItem(browseId: browseId, title: title, subtitle: subtitle, thumbnailUrl: thumb, type: type)
    }

    private static func parseSubscriptionState(_ root: [String: Any], fallbackChannelId: String?) -> SubscriptionState? {
        guard let sub = collectRenderers(root, named: "subscribeButtonRenderer").first else { return nil }
        let channelId = (sub["channelId"] as? String) ?? fallbackChannelId ?? ""
        guard !channelId.isEmpty else { return nil }
        let subscribed = (sub["subscribed"] as? Bool) ?? false
        return SubscriptionState(channelId: channelId, subscribed: subscribed)
    }

    private static func parseLibraryState(_ root: [String: Any]) -> LibraryState? {
        for toggle in collectRenderers(root, named: "toggleButtonRenderer") {
            let defEndpoint = (toggle["defaultServiceEndpoint"] as? [String: Any])?["likeEndpoint"] as? [String: Any]
            let target = defEndpoint?["target"] as? [String: Any]
            if let playlistId = target?["playlistId"] as? String {
                let toggled = (toggle["isToggled"] as? Bool) ?? false
                return LibraryState(playlistId: playlistId, saved: toggled)
            }
        }
        return nil
    }

    // MARK: - Helpers

    static func collectRenderers(_ node: Any, named key: String) -> [[String: Any]] {
        var result: [[String: Any]] = []
        func walk(_ current: Any) {
            if let dict = current as? [String: Any] {
                if let match = dict[key] as? [String: Any] {
                    result.append(match)
                }
                for value in dict.values { walk(value) }
            } else if let arr = current as? [Any] {
                for item in arr { walk(item) }
            }
        }
        walk(node)
        return result
    }

    static func findContinuation(_ node: Any) -> String? {
        if let dict = node as? [String: Any] {
            if let next = dict["nextContinuationData"] as? [String: Any],
               let token = next["continuation"] as? String, !token.isEmpty {
                return token
            }
            if let cmd = dict["continuationCommand"] as? [String: Any],
               let token = cmd["token"] as? String, !token.isEmpty {
                return token
            }
            for value in dict.values {
                if let found = findContinuation(value) { return found }
            }
        } else if let arr = node as? [Any] {
            for item in arr {
                if let found = findContinuation(item) { return found }
            }
        }
        return nil
    }

    static func runsText(_ obj: Any?, key: String = "runs") -> String? {
        guard let dict = obj as? [String: Any] else { return nil }
        if let simple = dict["simpleText"] as? String { return simple }
        if let sub = dict[key] as? [String: Any] { return runsText(sub) }
        guard let runs = dict["runs"] as? [[String: Any]] else { return nil }
        let joined = runs.compactMap { $0["text"] as? String }.joined()
        return joined.isEmpty ? nil : joined
    }

    static func extractThumbnail(_ obj: Any?) -> String? {
        guard let dict = obj as? [String: Any] else { return nil }
        if let thumbs = (dict["musicThumbnailRenderer"] as? [String: Any])?["thumbnail"] as? [String: Any],
           let list = thumbs["thumbnails"] as? [[String: Any]],
           let url = list.last?["url"] as? String {
            return url
        }
        if let list = dict["thumbnails"] as? [[String: Any]],
           let url = list.last?["url"] as? String {
            return url
        }
        for value in dict.values {
            if let url = extractThumbnail(value) { return url }
        }
        return nil
    }

    private static func extractArtists(from obj: Any?) -> [ArtistRef] {
        guard let dict = obj as? [String: Any], let runs = dict["runs"] as? [[String: Any]] else { return [] }
        var refs: [ArtistRef] = []
        for run in runs {
            guard let text = run["text"] as? String,
                  let nav = run["navigationEndpoint"] as? [String: Any],
                  let browse = nav["browseEndpoint"] as? [String: Any],
                  let browseId = browse["browseId"] as? String,
                  browseId.hasPrefix("UC") else { continue }
            refs.append(ArtistRef(name: text, browseId: browseId))
        }
        return refs
    }

    private static func extractAlbum(from obj: Any?) -> (name: String, browseId: String)? {
        guard let dict = obj as? [String: Any], let runs = dict["runs"] as? [[String: Any]] else { return nil }
        for run in runs {
            guard let text = run["text"] as? String,
                  let nav = run["navigationEndpoint"] as? [String: Any],
                  let browse = nav["browseEndpoint"] as? [String: Any],
                  let browseId = browse["browseId"] as? String,
                  browseId.hasPrefix("MPRE") || browseId.hasPrefix("OLAK") else { continue }
            return (text, browseId)
        }
        return nil
    }

    private static func isDurationToken(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: ":")
        guard parts.count == 2 || parts.count == 3 else { return false }
        guard parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }) else { return false }
        if parts.count == 2 {
            return parts[1].count == 2
        }
        return parts[1].count == 2 && parts[2].count == 2
    }

    private static func extractDuration(from renderer: [String: Any]) -> String? {
        let fixed = renderer["fixedColumns"] as? [[String: Any]] ?? []
        for col in fixed {
            if let text = runsText((col["musicResponsiveListItemFixedColumnRenderer"] as? [String: Any])?["text"])?
                .trimmingCharacters(in: .whitespacesAndNewlines),
               isDurationToken(text) {
                return text
            }
        }
        let flex = renderer["flexColumns"] as? [[String: Any]] ?? []
        for col in flex.dropFirst() {
            if let textObj = (col["musicResponsiveListItemFlexColumnRenderer"] as? [String: Any])?["text"] as? [String: Any],
               let runs = textObj["runs"] as? [[String: Any]] {
                for run in runs.reversed() {
                    if let raw = run["text"] as? String {
                        let candidate = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                        if isDurationToken(candidate) {
                            return candidate
                        }
                    }
                }
            }
            if let full = runsText((col["musicResponsiveListItemFlexColumnRenderer"] as? [String: Any])?["text"]) {
                for part in full.components(separatedBy: "•").reversed() {
                    let candidate = part.trimmingCharacters(in: .whitespacesAndNewlines)
                    if isDurationToken(candidate) {
                        return candidate
                    }
                }
            }
        }
        return nil
    }
}
