import 'package:dio/dio.dart';
import 'package:xml/xml.dart';

import '../data/models/track.dart';

class PodcastFeed {
  final Podcast podcast;
  final List<Track> episodes;

  /// Episode address → its date as the feed writes it (shown under it).
  final Map<String, String> descriptions;

  /// Episode address → when it came out (1.25.0: new episodes).
  final Map<String, DateTime> published;

  /// Episode address → the show's notes for it, as plain text (1.25.0).
  final Map<String, String> notes;

  const PodcastFeed(this.podcast, this.episodes, this.descriptions, {this.published = const {}, this.notes = const {}});
}

/// An RSS date (RFC 822 / 2822, 「Wed, 02 Dec 2026 10:00:00 +0800」 or GMT),
/// null when it can't be read.
DateTime? parseRssDate(String? s) {
  if (s == null) return null;
  final m = RegExp(r'(\d{1,2})\s+([A-Za-z]{3})[a-z]*\s+(\d{2,4})\s+(\d{1,2}):(\d{2})(?::(\d{2}))?\s*([+-]\d{4}|[A-Za-z]+)?').firstMatch(s);
  if (m == null) return null;
  const months = ['jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', 'nov', 'dec'];
  final month = months.indexOf(m[2]!.toLowerCase()) + 1;
  if (month == 0) return null;
  var year = int.parse(m[3]!);
  if (year < 100) year += 2000;
  final utc = DateTime.utc(year, month, int.parse(m[1]!), int.parse(m[4]!), int.parse(m[5]!), int.tryParse(m[6] ?? '') ?? 0);
  final zone = m[7];
  if (zone == null || !RegExp(r'^[+-]\d{4}$').hasMatch(zone)) return utc;
  final minutes = int.parse(zone.substring(1, 3)) * 60 + int.parse(zone.substring(3));
  return utc.subtract(Duration(minutes: zone.startsWith('-') ? -minutes : minutes));
}

/// Show notes as plain text: tags out, paragraphs kept, entities read.
String plainNotes(String html) {
  var s = html
      .replaceAll(RegExp(r'<\s*br\s*/?\s*>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'</\s*(p|div|li|h\d)\s*>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'<[^>]+>'), '');
  const entities = {'&amp;': '&', '&lt;': '<', '&gt;': '>', '&quot;': '"', '&#39;': "'", '&apos;': "'", '&nbsp;': ' '};
  entities.forEach((k, v) => s = s.replaceAll(k, v));
  s = s.replaceAllMapped(RegExp(r'&#(\d+);'), (m) => String.fromCharCode(int.parse(m[1]!)));
  return s.split('\n').map((l) => l.trim()).join('\n').replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
}

class PodcastService {
  final _dio = Dio(BaseOptions(connectTimeout: const Duration(seconds: 15), receiveTimeout: const Duration(seconds: 30)));

  Future<PodcastFeed> fetch(String feedUrl) async {
    final res = await _dio.get<String>(feedUrl, options: Options(responseType: ResponseType.plain));
    return parse(res.data ?? '', feedUrl);
  }

  /// A feed's text read into its show and episodes.
  static PodcastFeed parse(String xml, String feedUrl) {
    final doc = XmlDocument.parse(xml);
    final channel = doc.findAllElements('channel').first;
    String? text(XmlElement e, String name) {
      final found = e.childElements.where((c) => c.name.qualified == name || c.name.local == name);
      return found.isEmpty ? null : found.first.innerText.trim();
    }

    final image = channel.findElements('itunes:image').firstOrNull?.getAttribute('href') ??
        channel.findElements('image').firstOrNull?.findElements('url').firstOrNull?.innerText.trim();
    final podcast = Podcast(
      feedUrl,
      text(channel, 'title') ?? feedUrl,
      text(channel, 'itunes:author') ?? text(channel, 'author') ?? '',
      image,
    );
    final episodes = <Track>[];
    final descriptions = <String, String>{};
    final published = <String, DateTime>{};
    final notes = <String, String>{};
    for (final item in channel.findElements('item')) {
      final enclosure = item.findElements('enclosure').firstOrNull;
      final url = enclosure?.getAttribute('url');
      if (url == null) continue;
      final epImage = item.findElements('itunes:image').firstOrNull?.getAttribute('href') ?? image;
      episodes.add(Track.fromUrl(
        url,
        title: text(item, 'title') ?? url,
        artist: podcast.title,
        album: podcast.title,
        art: epImage,
        source: TrackSource.podcast,
        durationMs: parseDuration(text(item, 'itunes:duration')),
      ));
      final pub = text(item, 'pubDate');
      if (pub != null) descriptions[url] = pub.length > 16 ? pub.substring(0, 16) : pub;
      final date = parseRssDate(pub);
      if (date != null) published[url] = date;
      final about = text(item, 'content:encoded') ?? text(item, 'description') ?? text(item, 'itunes:summary');
      if (about != null && about.isNotEmpty) notes[url] = plainNotes(about);
    }
    return PodcastFeed(podcast, episodes, descriptions, published: published, notes: notes);
  }

  static int? parseDuration(String? s) {
    if (s == null || s.isEmpty) return null;
    final parts = s.split(':').map((e) => int.tryParse(e) ?? 0).toList();
    var secs = 0;
    for (final x in parts) {
      secs = secs * 60 + x;
    }
    return secs * 1000;
  }
}
