# OuOPlayer 隱私權政策

最後更新：2026 年 11 月 22 日

OuOPlayer 是在 Android 和 Windows 上播放本機音樂的開源 App。它沒有廣告，不需要註冊帳號，也不收集你的音樂庫、播放紀錄或個人資料。開發者唯一收到的，是下面「匿名使用人數」說明的匿名統計。

## 一般使用

播放清單、收聽紀錄、歌詞、封面和設定都存在你的裝置上。播放本機音樂不需要網路。

只有在下列情況會連網，而且只送出列出的資料：

| 用途 | 連到 | 送出的資料 |
|---|---|---|
| 找歌詞 | LRCLIB | 歌名、歌手、專輯、長度 |
| 歌手照片 | Deezer | 歌手名字 |
| 找封面、Podcast 搜尋 | Apple iTunes | 歌名、歌手或搜尋文字 |
| 線上搜尋、補下載缺少的歌曲 | 使用者選的平台（YT Music、YouTube、SoundCloud） | 搜尋文字，或歌名和歌手 |
| 找原文歌名 | mora、OTOTOY、YouTube Music | 歌名和歌手 |
| 檢查更新、下載元件 | OuOPlayer 的更新伺服器 | 只送出更新檢查請求，不含你的音樂或帳號資料 |
| 匿名使用人數 | OuOPlayer 的更新伺服器 | 隨機代碼、版本號、平台，每天一次 |
| 在 Discord 顯示正在聽的歌（Windows，預設關閉） | 電腦上的 Discord，再由 Discord 傳送 | 歌名、歌手、播放進度、封面網址、含歌名／歌手／長度的「Open OuOPlayer」連結 |
| 下載、串流、Podcast | 你自己貼上或訂閱的網址 | 取得內容所需的請求 |

這些服務各有自己的隱私權政策，網路連線本身也會讓對方看到你的 IP 位址。

## 匿名使用人數

每天一次送出隨機代碼、版本號和平台到 OuOPlayer 的更新伺服器，用來統計使用人數；不含個人資料，不記錄 IP 位址，保留 90 天。

## Discord 狀態

這是 Windows 版的選用功能，預設關閉，在「設定 → 播放」開啟或關閉。

- 開啟且正在播放時，上表的資料會交給電腦上的 Discord，看得到你 Discord 狀態的人都會看到正在聽的歌。誰看得到由你的 Discord 設定決定。
- 暫停、試聽或關掉這個功能時會清掉狀態。
- 為了顯示封面，會用歌名、歌手和專輯名向 Apple iTunes 查詢，不會上傳你的封面或歌曲檔案。
- 別人按下「Open OuOPlayer」時，瀏覽器會開啟 OuOPlayer 在 GitHub Pages 上的網頁，網址裡含歌名、歌手和長度，GitHub 會收到這個網址。
- 這些資料不會經過開發者的伺服器。

## Google 雲端硬碟同步

同步是選用功能，只有你在「設定 → 同步」登入 Google 帳號後才會啟用。

**App 使用的 Google 權限**

OuOPlayer 使用 Google Drive API 的 `drive.appdata` 權限。這個權限只能存取雲端硬碟裡 OuOPlayer 專用的隱藏資料夾，**無法看到你雲端硬碟裡的其他檔案**。

**會傳到你自己雲端硬碟的資料**

- 你勾選要同步的播放清單，以及「已按讚的歌曲」（如果有勾選）
- 這些清單裡的歌曲資訊：歌名、歌手、專輯、長度、封面
- 為了傳到另一台裝置而暫存的歌曲檔案，對方下載後會從雲端移除
- 你修改過的歌曲資料和歌詞，以及封面在 Apple iTunes 上的網址（用來讓 Discord 狀態顯示同一張封面）
- 收聽紀錄：歌名、歌手、專輯、播放時間和收聽長度（含同一次播放每台各聽了多久）
- Podcast：訂閱的節目（RSS 網址、名稱、主持人、圖片）、取消訂閱的時間，以及每一集聽到哪裡、是否聽完（不含下載的檔案）
- 同步清單的佇列：每份勾選同步的清單裡歌曲的播放順序（歌名和歌手）、播到哪一首、是否隨機播放，以及最後操作的時間和裝置（不含播放秒數）
- 裝置名稱（可在「設定 → 同步」更改）
- 裝置名稱和最後上線時間，用來判斷每台裝置的同步狀態

**資料的去向**

這些資料直接在你的裝置和你自己的 Google 雲端硬碟之間傳輸，不會經過開發者的伺服器。開發者無法存取你的雲端硬碟，也看不到這些資料。登入憑證只存在你的裝置上。

OuOPlayer 不會出售 Google 使用者資料，不會用來投放廣告，也不會分享給第三方。OuOPlayer 對 Google API 取得資料的使用，遵守 [Google API 服務使用者資料政策](https://developers.google.com/terms/api-services-user-data-policy)，包括其中的「有限使用」要求，只用來提供你啟用的同步功能。

**如何停止與刪除**

- 在「設定 → 同步」登出，就會停止同步。
- 到 [Google 帳號的第三方連結](https://myaccount.google.com/connections) 移除 OuOPlayer，可撤銷存取權。
- 雲端資料存在你的雲端硬碟中，可以在 Google 雲端硬碟網頁版的「設定 → 管理應用程式」找到 OuOPlayer，選擇「刪除隱藏的應用程式資料」。
- 解除安裝 App 時，手機上的資料會一併移除；Windows 會詢問是否刪除。

## 兒童

OuOPlayer 不是專為兒童設計，也不會刻意收集兒童的資料。

## 政策變更

本政策有變更時會更新這個頁面和最後更新日期。

## 聯絡方式

有任何問題，請到 [GitHub Issues](https://github.com/HowardWang818/OuOPlayer/issues) 提出。

---

# OuOPlayer Privacy Policy

Last updated: November 22, 2026

OuOPlayer is an open-source app for playing local music on Android and Windows. It has no ads, needs no account, and collects none of your library, listening history or personal data. The only thing the developer receives is the anonymous count described under Anonymous user count.

## Everyday use

Playlists, listening history, lyrics, covers and settings stay on your device. Playing local music needs no network.

The app goes online only in these cases, and sends only what is listed:

| Purpose | Service | Data sent |
|---|---|---|
| Finding lyrics | LRCLIB | Title, artist, album, length |
| Artist photos | Deezer | Artist name |
| Finding covers, podcast search | Apple iTunes | Title, artist or search text |
| Online search, downloading missing songs | The platform the user picks (YT Music, YouTube, SoundCloud) | Search text, or title and artist |
| Original-language titles | mora, OTOTOY, YouTube Music | Title and artist |
| Checking for updates, download parts | OuOPlayer's update server | An update request only, with none of your music or account data |
| Anonymous user count | OuOPlayer's update server | A random id, the version and the platform, once a day |
| Showing the current song on Discord (Windows, off by default) | Discord on your PC, which passes it on | Title, artist, progress, cover address, and an "Open OuOPlayer" link holding the title, artist and length |
| Downloads, streams, podcasts | Addresses you enter or subscribe to | The requests needed to fetch them |

Each service has its own privacy policy, and any connection shows your IP address to that service.

## Anonymous user count

Once a day the app sends a random id, its version and platform to OuOPlayer's update server to count users; no personal data, no IP address kept, deleted after 90 days.

## Discord status

An optional feature of the Windows app, off by default and switched in Settings → Playback.

- While it is on and a song plays, the data in the table above is handed to Discord on your PC, and anyone who can see your Discord status sees the song. Your Discord settings decide who that is.
- The status is cleared when you pause, play a preview or switch the feature off.
- To show a cover, the title, artist and album name are looked up on Apple iTunes. Your cover and song files are not uploaded.
- When someone presses "Open OuOPlayer", their browser opens OuOPlayer's page on GitHub Pages. Its address holds the title, artist and length, so GitHub receives them.
- None of this goes through a server of the developer.

## Google Drive sync

Sync is optional and starts only after you sign in to Google in Settings → Sync.

**The Google permission used**

OuOPlayer uses the Google Drive API `drive.appdata` scope. It reaches only OuOPlayer's own hidden folder in Drive, and **cannot see any of your other Drive files**.

**What goes to your own Google Drive**

- The playlists you choose to sync, and Liked Songs if you choose it
- Song details in those playlists: title, artist, album, length, cover
- Song files held for your other device, removed once that device has them
- Song details and lyrics you edited, and where on Apple iTunes a cover came from (so the Discord status shows the same cover)
- Listening history: title, artist, album, time played and time listened
- Podcasts: the shows you subscribe to (feed address, title, host, image), when you unsubscribed, and where you stopped in each episode and whether you finished it (not the downloaded files)
- The queues of synced playlists: the play order of each synced list (song titles and artists), which song it is at, whether it is shuffled, and when and on which device it was last changed (not the second within the song)
- The device name (can be changed in Settings → Sync)
- For a play continued on another device, how long each device played it
- Device name and last seen time, used to track each device's sync

**Where it goes**

This data travels directly between your devices and your own Google Drive, not through any server of the developer. The developer has no access to your Drive and cannot see this data. Sign-in credentials stay on your device.

OuOPlayer does not sell Google user data, use it for advertising, or share it with third parties. OuOPlayer's use of information received from Google APIs adheres to the [Google API Services User Data Policy](https://developers.google.com/terms/api-services-user-data-policy), including the Limited Use requirements, and serves only the sync you turned on.

**Stopping and deleting**

- Sign out in Settings → Sync to stop syncing.
- Remove OuOPlayer from [your Google Account's third-party connections](https://myaccount.google.com/connections) to revoke access.
- The cloud data lives in your Drive: on the Google Drive website, open Settings → Manage Apps, find OuOPlayer and choose Delete hidden app data.
- Uninstalling removes the app's data on a phone; on Windows the uninstaller asks.

## Children

OuOPlayer is not designed for children and does not knowingly collect their data.

## Changes

Changes to this policy are posted on this page with a new date.

## Contact

Please open an issue at [GitHub Issues](https://github.com/HowardWang818/OuOPlayer/issues).
