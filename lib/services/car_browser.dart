import 'dart:async';

import '../config/demo.dart';

import 'artist_images.dart';

import 'package:audio_service/audio_service.dart';
import 'package:rxdart/rxdart.dart';

import '../data/db/database.dart';
import '../data/models/track.dart';

/// The library as Android Auto (and other media browsers) see it: folders
/// of lists, lists of songs. A song's id is 「list id#index」, so playing it
/// queues the whole list from that song.
class CarBrowser {
  CarBrowser(this.db, {this.episodes});

  final AppDatabase db;

  /// Episodes of a subscribed podcast (fetched from its feed).
  final Future<List<Track>> Function(String feedUrl)? episodes;

  /// 1.27.5: the address of what is playing; its rows get ▶.
  String? Function()? playingUri;

  static const playingMark = '▶ ';

  // 1.27.5: an episode's listening state (androidx.media.utils.MediaConstants);
  // the car shows it if it can (some draw a progress bar).
  static const playbackStatus = 'android.media.extra.PLAYBACK_STATUS';
  static const notPlayed = 0, partlyPlayed = 1, fullyPlayed = 2;
  static const completion = 'androidx.media.MediaItem.Extras.COMPLETION_PERCENTAGE';

  /// The extras for an episode with [p] as its progress (null: never played).
  static Map<String, dynamic> episodeExtras(({Duration position, Duration? duration, bool finished})? p, Duration? length) {
    if (p == null || (!p.finished && p.position == Duration.zero)) return {playbackStatus: notPlayed};
    if (p.finished) return {playbackStatus: fullyPlayed, completion: 1.0};
    final total = p.duration ?? length;
    return {
      playbackStatus: partlyPlayed,
      if (total != null && total.inMilliseconds > 0) completion: (p.position.inMilliseconds / total.inMilliseconds).clamp(0.0, 1.0),
    };
  }

  static const root = AudioService.browsableRootId;
  static const recent = AudioService.recentRootId;

  /// The four tabs, laid out like the phone app (Android Auto shows at most four).
  static const home = 'home';
  static const library = 'library';
  static const podcasts = 'podcasts';
  static const albums = 'albums';
  static const artists = 'artists';
  static const liked = 'liked';

  /// Big lists are cut short; the car's screen can't show more anyway.
  static const maxItems = 200;
  static const homeRow = 8;

  // Android Auto layout hints (androidx.media.utils.MediaConstants). Newer
  // versions read them from each folder, so every folder carries its own.
  static const browsableHint = 'android.media.browse.CONTENT_STYLE_BROWSABLE_HINT';
  static const playableHint = 'android.media.browse.CONTENT_STYLE_PLAYABLE_HINT';
  static const groupTitle = 'android.media.browse.CONTENT_STYLE_GROUP_TITLE_HINT';
  static const styleList = 1, styleGrid = 2;

  /// Given to AudioServiceConfig: defaults, plus the search button.
  static const rootExtras = <String, dynamic>{
    'android.media.browse.CONTENT_STYLE_SUPPORTED': true,
    browsableHint: styleGrid,
    playableHint: styleList,
    'android.media.browse.SEARCH_SUPPORTED': true,
  };

  static const _artAuthority = '$appPackage.art';

  /// The car can't open the app's files: local covers go through
  /// ArtProvider (which only serves the art cache and playlist covers),
  /// cropped to a square, or a circle for artists.
  static Uri? artUri(String? art, {bool circle = false}) {
    if (art == null || art.isEmpty) return null;
    if (art.startsWith('http')) return Uri.tryParse(art);
    return Uri.parse('content://$_artAuthority/${circle ? 'circle' : 'sq'}/${Uri.encodeComponent(art)}');
  }

  /// A folder icon on an accent tile (for grids).
  static Uri icon(String name) => Uri.parse('content://$_artAuthority/icon/$name');

  /// A tab icon: a plain vector the car tints itself.
  static Uri tabIcon(String drawable) => Uri.parse('android.resource://$appPackage/drawable/$drawable');

  /// A browsable entry. [children]: how its own content is laid out.
  static MediaItem folder(String id, String title,
          {String? subtitle, String? art, bool circle = false, String? icon, Uri? iconUri, String? group, int children = styleGrid}) =>
      MediaItem(
        id: id,
        title: title,
        artist: subtitle,
        playable: false,
        artUri: artUri(art, circle: circle) ?? iconUri ?? (icon == null ? null : CarBrowser.icon(icon)),
        extras: {
          if (group != null) groupTitle: group,
          browsableHint: children,
          playableHint: styleList,
        },
      );

  /// A list of songs (playlist, album…): opens as a list.
  static MediaItem songList(String id, String title, {String? subtitle, String? art, String? icon, String? group}) =>
      folder(id, title, subtitle: subtitle, art: art, icon: icon, group: group, children: styleList);

  Future<List<MediaItem>> children(String parent) async {
    switch (parent) {
      case root:
        return [
          folder(home, '首頁', iconUri: tabIcon('car_home')),
          songList(recent, '最近播放', icon: 'recent').copyWith(artUri: tabIcon('car_recent')),
          folder(library, '音樂庫', iconUri: tabIcon('car_library')),
          folder(podcasts, 'Podcast', iconUri: tabIcon('car_podcast')),
        ];
      case home:
        // Like the phone's home page.
        final recentAlbums = <String, Track>{};
        for (final t in await db.recentlyPlayed(limit: 40)) {
          if (t.album != '未知專輯') recentAlbums.putIfAbsent(t.album, () => t);
        }
        return [
          songList(liked, '已按讚的歌曲', icon: 'favorite', group: '快速播放'),
          songList('smart:${SmartList.mostPlayed.name}', SmartList.mostPlayed.label, icon: 'smart', group: '快速播放'),
          songList('smart:${SmartList.recentlyAdded.name}', SmartList.recentlyAdded.label, icon: 'smart', group: '快速播放'),
          for (final t in recentAlbums.values.take(homeRow))
            songList('album:${t.album}', t.album, subtitle: t.artist, art: t.art, icon: 'album', group: '最近播放'),
          for (final a in await db.recentAlbums(limit: homeRow))
            songList('album:${a.name}', a.name, subtitle: a.artist, art: a.art, icon: 'album', group: '最近加入的專輯'),
          for (final p in (await db.playlists()).take(homeRow))
            songList('pl:${p.id}', p.name, subtitle: '${p.count} 首', art: p.art, icon: 'playlist', group: '你的播放清單'),
        ];
      case library:
        // Like the phone's library page.
        return [
          songList(liked, '已按讚的歌曲', icon: 'favorite', group: '播放清單'),
          for (final p in await db.playlists()) songList('pl:${p.id}', p.name, subtitle: '${p.count} 首', art: p.art, icon: 'playlist', group: '播放清單'),
          for (final s in SmartList.values) songList('smart:${s.name}', s.label, icon: 'smart', group: '智慧播放清單'),
          folder(albums, '專輯', icon: 'album', group: '瀏覽'),
          folder(artists, '演出者', icon: 'artist', group: '瀏覽'),
        ];
      case albums:
        return [
          for (final a in (await db.albums()).take(maxItems)) songList('album:${a.name}', a.name, subtitle: a.artist, art: a.art, icon: 'album'),
        ];
      case artists:
        return [
          for (final a in (await db.artists()).take(maxItems))
            folder('artist:${a.name}', a.name,
                subtitle: '${a.count} 首', art: ArtistImages.cached(a.name) ?? a.art, circle: true, icon: 'artist', children: styleList),
        ];
      case podcasts:
        return [
          for (final p in await db.podcasts()) songList('podcast:${p.feedUrl}', p.title, subtitle: p.author, art: p.image, icon: 'podcast'),
        ];
    }
    final tracks = [for (final t in await tracksOf(parent)) if (t.source != TrackSource.missing) t];
    final now = playingUri?.call();
    // 1.27.8: a song list starts with 隨機播放 (not a show's episodes, not
    // search results, not a list of one).
    final kind = parent.split(':').first;
    final withShuffle = tracks.length > 1 && kind != 'podcast' && kind != 'search';
    final progress = tracks.any((t) => t.isEpisode) ? await db.podcastProgress() : const <String, ({Duration position, Duration? duration, bool finished})>{};
    return [
      if (withShuffle)
        MediaItem(id: '$parent#$shuffleRow', title: '隨機播放', playable: true, artUri: tabIcon('ic_action_shuffle')),
      for (var i = 0; i < tracks.length && i < maxItems; i++)
        MediaItem(
          id: '$parent#$i',
          title: now != null && tracks[i].uri == now ? '$playingMark${tracks[i].title}' : tracks[i].title,
          extras: tracks[i].isEpisode ? episodeExtras(progress[tracks[i].uri], tracks[i].duration) : null,
          artist: tracks[i].artist,
          album: tracks[i].album,
          duration: tracks[i].duration,
          artUri: artUri(tracks[i].art),
          playable: true,
        ),
    ];
  }

  /// Whether what plays is an episode (set with [playingUri]).
  bool Function()? playingEpisode;

  /// 1.29.2: all that shows of a list, to tell whether it changed. A show's
  /// episodes come from the internet, so there only what this device knows
  /// counts: how far each was heard, and which one plays.
  Future<String> look(String parent) async {
    if (parent.startsWith('podcast:')) {
      return '${await db.podcastProgress()}|${playingEpisode?.call() ?? false ? playingUri?.call() : null}';
    }
    return [
      for (final m in await children(parent)) '${m.id}|${m.title}|${m.artist}|${m.album}|${m.duration}|${m.artUri}|${m.extras}',
    ].join('\n');
  }

  /// The songs of a list id (empty for unknown ids).
  Future<List<Track>> tracksOf(String listId) async {
    final colon = listId.indexOf(':');
    final kind = colon < 0 ? listId : listId.substring(0, colon);
    final arg = colon < 0 ? '' : listId.substring(colon + 1);
    switch (kind) {
      case liked:
        return db.favorites();
      case recent:
        return db.recentlyPlayed(limit: 50);
      case 'pl':
        final id = int.tryParse(arg);
        return id == null ? const [] : db.playlistTracks(id);
      case 'smart':
        final s = SmartList.values.where((s) => s.name == arg).firstOrNull;
        return s == null ? const [] : db.smartTracks(s);
      case 'album':
        return db.albumTracks(arg);
      case 'artist':
        return db.artistTracks(arg);
      case 'podcast':
        return episodes == null ? const [] : episodes!(arg);
      case 'search':
        return db.search(arg);
    }
    return const [];
  }

  /// 「list#index」 → the list and where to start.
  /// The 隨機播放 row's id is 「list id#shuffle」.
  static const shuffleRow = 'shuffle';

  /// [mediaId] is a list's 隨機播放 row: the list's songs to play shuffled.
  Future<List<Track>?> resolveShuffle(String mediaId) async {
    const tail = '#$shuffleRow';
    if (!mediaId.endsWith(tail)) return null;
    final list = [for (final t in await tracksOf(mediaId.substring(0, mediaId.length - tail.length))) if (t.source != TrackSource.missing) t];
    return list.isEmpty ? null : list;
  }

  Future<(List<Track>, int)?> resolve(String mediaId) async {
    final hash = mediaId.lastIndexOf('#');
    if (hash < 0) return null;
    final index = int.tryParse(mediaId.substring(hash + 1));
    if (index == null) return null;
    // 1.27.9: numbered like [children], without the missing songs.
    final list = [for (final t in await tracksOf(mediaId.substring(0, hash))) if (t.source != TrackSource.missing) t];
    if (index < 0 || index >= list.length) return null;
    return (list, index);
  }

  /// Voice / text search from the car.
  Future<List<MediaItem>> search(String query) => children('search:${query.trim()}');
}

/// What the car is served. Android Auto can start the app and ask for the
/// root before the library is ready; answering with nothing would leave the
/// car empty for good, so requests wait for [browser], and setting it (or a
/// library change, see [changed]) makes the car reload what it has open.
class CarLibrary {
  CarLibrary({this.waitLimit = const Duration(seconds: 15)});
  final Duration waitLimit;

  CarBrowser? _browser;
  final _ready = Completer<void>();

  /// One stream per list the car has opened; an event reloads that list.
  final _lists = <String, BehaviorSubject<Map<String, dynamic>>>{};

  /// What each list looked like when the car last got it (1.29.2).
  final _served = <String, String>{};

  CarBrowser? get browser => _browser;
  set browser(CarBrowser? b) {
    _browser = b;
    if (b != null && !_ready.isCompleted) _ready.complete();
    changed();
  }

  /// Every open list, whatever is in it.
  void changed() {
    for (final s in _lists.values) {
      s.add(const {});
    }
  }

  Future<void>? _refreshing;
  bool _again = false;

  /// 1.29.2: only the open lists that now look different. Reloading them all
  /// at every song kept the car's screen busy while it draws the map.
  Future<void> refresh() {
    _again = true;
    return _refreshing ??= _refresh().whenComplete(() => _refreshing = null);
  }

  Future<void> _refresh() async {
    while (_again) {
      _again = false;
      for (final MapEntry(key: id, value: list) in _lists.entries.toList()) {
        final before = _served[id];
        String? now;
        try {
          now = await _browser?.look(id);
        } catch (_) {}
        if (before != null && before == now) continue;
        // Kept at once: the same change isn't told twice before the car asks.
        if (now != null) _served[id] = now;
        list.add(const {});
      }
    }
  }

  ValueStream<Map<String, dynamic>> subscribe(String parentMediaId) =>
      _lists.putIfAbsent(parentMediaId, BehaviorSubject<Map<String, dynamic>>.new);

  Future<List<MediaItem>> children(String parentMediaId) async {
    try {
      if (_browser == null) await _ready.future.timeout(waitLimit);
      final b = _browser;
      if (b == null) return const [];
      // Taken before the list: a change in between is told, not missed.
      if (_lists.containsKey(parentMediaId)) _served[parentMediaId] = await b.look(parentMediaId);
      return await b.children(parentMediaId);
    } catch (_) {
      return const [];
    }
  }
}
