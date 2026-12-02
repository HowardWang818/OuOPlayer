<p align="right"><a href="README.md">繁體中文</a></p>

<p align="center">
  <img src="assets/icon/app_icon_dark.png" width="96" alt="OuOPlayer">
</p>

<h1 align="center">OuOPlayer</h1>

<p align="center">
  A local music player as easy to use as a streaming app<br>
  Android ・ Windows ・ Free ・ Open source (GPL-3.0) ・ No ads, no data collection
</p>

<p align="center">
  <a href="https://github.com/HowardWang818/OuOPlayer/releases/latest"><b>Download the latest version</b></a>
</p>

> The app itself is in Traditional Chinese.

## Screenshots

<p align="center">
  <img src="docs/screenshots/pc_home.jpg" width="100%" alt="Home on Windows">
</p>

13 built-in colour themes, each in light and dark, or one made from a colour you pick:

<p align="center">
  <img src="docs/screenshots/pc_theme_light_1.jpg" width="32%" alt="Catppuccin (light)">
  <img src="docs/screenshots/pc_theme_light_2.jpg" width="32%" alt="Sakura (light)">
  <img src="docs/screenshots/pc_theme_light_3.jpg" width="32%" alt="Everforest (light)">
</p>

<p align="center">
  <img src="docs/screenshots/pc_theme_dark_1.jpg" width="32%" alt="Lavender (dark)">
  <img src="docs/screenshots/pc_theme_dark_2.jpg" width="32%" alt="Tokyo Night (dark)">
  <img src="docs/screenshots/pc_theme_dark_3.jpg" width="32%" alt="Gruvbox (dark)">
</p>

On the phone:

<table>
  <tr>
    <td align="center"><img src="docs/screenshots/phone_home.jpg" width="160" alt="Home"><br><sub>Home</sub></td>
    <td align="center"><img src="docs/screenshots/phone_library.jpg" width="160" alt="Library"><br><sub>Library</sub></td>
    <td align="center"><img src="docs/screenshots/phone_playlist.jpg" width="160" alt="Playlist"><br><sub>Playlist</sub></td>
    <td align="center"><img src="docs/screenshots/phone_player_blur.jpg" width="160" alt="Player (blurred cover)"><br><sub>Player (blurred cover)</sub></td>
    <td align="center"><img src="docs/screenshots/phone_player_vinyl.jpg" width="160" alt="Player (record)"><br><sub>Player (record)</sub></td>
  </tr>
  <tr>
    <td align="center"><img src="docs/screenshots/phone_lyrics.jpg" width="160" alt="Synced lyrics"><br><sub>Synced lyrics</sub></td>
    <td align="center"><img src="docs/screenshots/phone_queue.jpg" width="160" alt="Queue"><br><sub>Queue</sub></td>
    <td align="center"><img src="docs/screenshots/phone_search.jpg" width="160" alt="Search"><br><sub>Search</sub></td>
    <td align="center"><img src="docs/screenshots/phone_stats.jpg" width="160" alt="Listening stats"><br><sub>Listening stats</sub></td>
    <td align="center"><img src="docs/screenshots/phone_themes.jpg" width="160" alt="Themes"><br><sub>Themes</sub></td>
  </tr>
</table>

<sub>All artists, songs and covers in the screenshots are made-up demo data.</sub>

## Download

Get it from [Releases](https://github.com/HowardWang818/OuOPlayer/releases/latest):

| Platform | File | Notes |
|---|---|---|
| Android 7.0+ | `OuOPlayer-<version>-arm64-v8a.apk` | For most phones; updates itself after that |
| Windows 64-bit | `OuOPlayer-<version>-windows-setup.exe` | Installer; updates itself after that |
| Windows 64-bit | `OuOPlayer-<version>-windows-x64.zip` | Unzip and run; new versions are a manual download |

## Features

**Playback**
- Background playback, controls in the notification, on the lock screen, and from Bluetooth headphones and car buttons
- Equalizer, volume normalization, fade on play/pause, sleep timer
- Drag to reorder the queue; keep playing at random when it ends
- Shuffle plays songs you haven't heard first

**Phone and PC sync**
- Syncs the playlists you choose through your own Google Drive, and moves songs between devices by itself
- A song missing from a synced playlist always goes to the device without it, even when the two name it differently (romaji vs. the original)
- Deleting a synced playlist deletes it on that device only; the other keeps it
- Edited song details, lyrics and listening history sync too
- Each playlist remembers its own queue and where it is; a synced list carries on with the next song on your other device

**Windows**
- Sidebar, now-playing panel and full-screen player, with a layout you can drag to fit
- Customizable keyboard shortcuts, and keyboard media keys
- Keep playing in the system tray when the window closes, and start with Windows
- Show the song you're playing on Discord, with an "Open OuOPlayer" button for others to play the same song (off by default)

**Library**
- Scans the music on your phone or PC, sorted by album, artist and song
- Browse by folder, and create, rename or delete folders and move songs between them right in the app
- Finds proper cover art for songs without one; artist photos fetched automatically, or pick your own and rename artists
- Select several songs to edit their details, add them to a playlist, hide or delete them at once
- Deleting removes only the file: playlists and likes keep a greyed spot to fill again later, and play history carries over

**Playlists**
- Your own playlists and playlist folders, with custom covers
- Smart playlists: most played, recently added, not played lately, never played
- Share the song you're playing as a story or square card
- Import M3U and Spotify playlists (Spotify data export or Exportify CSV); songs you don't have yet keep their place and are filled in once they show up

**Lyrics**
- Synced lyrics scroll with the song; tap a line to jump there
- Looked up in the song file, a `.lrc` file next to it, then [LRCLIB](https://lrclib.net); fetch lyrics for a whole library or playlist in one go
- Japanese and Chinese songs get lyrics in the original script, not romanized versions
- The line being sung can show in Android Auto and in the notification

**Podcasts**
- Search, subscribe, download episodes (downloaded ones play offline and stay out of the music library)
- New episode counts, unplayed / downloaded filters, mark as played, show notes
- New episodes downloaded by themselves, played ones removed (both can be turned off)
- Remembers where you stopped in every episode; playback speed and silence skipping; subscriptions and progress sync to your other device

**Car and Bluetooth (Android)**
- Android Auto: browse playlists, albums and podcasts, or search by voice
- Resumes when Bluetooth headphones connect, pauses when they disconnect

**More**
- Listening stats and a year in review
- Manual backups, or automatic ones on a schedule you choose; restore only the parts you want (e.g. just the settings)
- Home screen widgets (4x1 and 2x2, Android)
- 13 colour themes (each in dark and light, or your own colour), follow the system, pure black; the player background, a record-style cover, list density and corners can all be changed; on Android the app icon can be light, dark, or follow the theme
- In-app updates (Android and the Windows installer)

**Downloads**
- Search online in Search → Online and download, or paste a link (using [yt-dlp](https://github.com/yt-dlp/yt-dlp)); finished files go straight into your library and the playlist you picked.
- Finds the right version: Japanese songs are searched in Japanese, covers and karaoke are left out.
- Files are named after the official title; 設定 → 下載與線上 → 整理檔名 (Settings → Downloads → Tidy file names) renames older ones.
- Only download content you have the rights to or that is free of copyright restrictions, and follow the source site's terms of service; you are responsible for what you download.

## FAQ

<details>
<summary>How do I sync my phone and PC?</summary>

Sign in with the same Google account in 設定 → 同步 (Settings → Sync) on both, then tick the playlists to sync. The data stays in an app-only folder in your own Drive, and the app can't see your other files. Songs on their way take up Drive space for a while and are removed once the other device has them. To not have a song, take it out of the synced playlist.
</details>

<details>
<summary>OuOPlayer doesn't show up in Android Auto</summary>

Android Auto only lists apps from the Play Store until you allow unknown sources:

1. Open Android Auto's settings on your phone (search for "Android Auto" in system settings).
2. Tap "Version" about 10 times and allow developer settings.
3. ⋮ (top right) → Developer settings → tick "Unknown sources".
4. Reconnect to the car.
</details>

<details>
<summary>Why the "Media management" permission?</summary>

When deleting or moving songs OuOPlayer didn't download, Android asks for confirmation every time. With media management allowed (設定 → 音樂庫 / Settings → Library), it doesn't. Everything works without it too.
</details>

<details>
<summary>Where do deleted songs go?</summary>

Playlists and likes keep a greyed spot for them, to download or receive again later. The file goes, on Android, to the system trash by default, where the Files app can restore them for about 30 days; on Windows, to the Recycle Bin. With "delete permanently" switched on in 設定 → 音樂庫, they can't be restored.
</details>

<details>
<summary>Lyrics not found, or the wrong song's?</summary>

On the lyrics screen tap 「不對？手動搜尋」 (Wrong? Search) to search with an edited title and artist. What you pick is kept.
</details>

<details>
<summary>Moving to a new phone?</summary>

On the old phone use 設定 → 備份與還原 → 備份資料 (Settings → Backup → Back up) to save one file, then 從檔案還原 (Restore from file) on the new one. Playlists, likes, play counts, podcasts and settings come along; songs are matched by file location or by title and artist.
</details>

## Privacy

OuOPlayer needs no account, shows no ads, and collects none of your library, listening history or personal data; the one exception is an anonymous user count. Playing your own music needs no internet at all. See the full [privacy policy](docs/PRIVACY.md).

It only goes online for the following, and only sends what's listed:

| For | Goes to | Sends | Turn off |
|---|---|---|---|
| Lyrics | LRCLIB | Title, artist, album, length | 設定 → 歌詞 (Settings → Lyrics) |
| Artist photos | Deezer | Artist name | 設定 → 音樂庫 (Settings → Library) |
| Cover art, podcast search | Apple iTunes | Title and artist, or your search text | Only when you use them |
| Online search, downloading missing songs | The platform you pick (YT Music, YouTube, SoundCloud) | Your search text, or title and artist | Only when you use them |
| Sync | Your own Google Drive | Chosen playlists, song details and files, lyrics, listening history | Off by default, 設定 → 同步 (Settings → Sync) |
| Discord status (Windows) | Discord on your PC; Apple iTunes for the cover | Title, artist, progress, cover address, a link holding the song's details; iTunes gets only the title, artist and album name | Off by default, 設定 → 播放 (Settings → Playback) |
| Update checks | OuOPlayer's update server | An update request only | 設定 → 關於與更新 (Settings → About and updates) |
| Anonymous user count | OuOPlayer's update server | Once a day: a random id, the version, the platform (no IP kept, deleted after 90 days) | — |
| Original-language titles | mora, OTOTOY, YouTube Music | Title and artist | Only when you use it |
| Downloads, streams, podcasts | The links you paste or subscribe to | — | Only when you use them |

## License

OuOPlayer is released under the [GNU General Public License v3.0](LICENSE).

Thanks to these open-source projects and services:
[Flutter](https://flutter.dev),
[just_audio](https://pub.dev/packages/just_audio),
[audio_service](https://pub.dev/packages/audio_service),
[media_kit](https://github.com/media-kit/media-kit),
[yt-dlp](https://github.com/yt-dlp/yt-dlp),
[youtubedl-android](https://github.com/JunkFood02/youtubedl-android),
[LRCLIB](https://lrclib.net),
[RapidFuzz](https://pub.dev/packages/rapidfuzz),
[Riverpod](https://riverpod.dev),
[sqflite](https://pub.dev/packages/sqflite).

## For developers

Building, versioning and releasing: [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) (in Chinese).

Most of the code was written together with an AI (Claude); the design, testing and the choices behind every version are HowardWang818's.
