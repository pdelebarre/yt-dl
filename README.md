# Guitar Downloader (yt-dl)

A native Mac app for downloading guitar lessons from YouTube. Paste or drag in a **video**, **playlist** or **channel** link and press **Download**. Lessons are saved as MP4s that play everywhere, sorted by channel and in course order, with chapters, artwork and the description (which usually links the tabs). Lessons you already have are skipped.

## Download

Get the latest build from **[Releases](https://github.com/pdelebarre/yt-dl/releases/latest)**:

* `Guitar-Downloader-apple-silicon.zip`: for Macs with an M-series chip
* `Guitar-Downloader-universal.zip`: for any Mac, including Intel

Unzip it and drag **Guitar Downloader** to Applications. The app isn't notarised by Apple, so the first time, right-click it and choose **Open**. On macOS 15 or later, go to System Settings → Privacy & Security → **Open Anyway**.

Nothing else is needed: yt-dlp, deno and ffmpeg are inside the app. Requires macOS 14 or later.

## Always up to date

GitHub Actions ([`build.yml`](.github/workflows/build.yml)) builds the app on a Mac:

* on every change to `main`,
* **every day**, when a new release of **yt-dlp**, **deno** or **ffmpeg** has come out. The app is rebuilt with the new versions and published as a new release; the release notes list the exact versions inside.
* on demand: Actions → *Build Guitar Downloader* → **Run workflow**.

Pull requests are built too, without being published. The last 5 releases are kept. Dependabot keeps the workflow's own actions current.

Inside the app, **Settings → Update yt-dlp** also updates yt-dlp in place between releases.

## Using it

* **Add links**: paste them in the bar at the top (several at once is fine), drag them from Safari or Chrome, or type a channel handle such as `@JustinGuitar`. A badge shows whether each one is a video, a playlist or a channel.
* **Download** (⌘D) works through the queue. Each card shows the video being downloaded, with its thumbnail, progress, speed and time left. **Stop** (⌘.) pauses; press Download again to carry on.
* **⋯ menu on a card**: Preview Videos (a list of what a playlist or channel would download), Show in Finder, Open on YouTube, Show Log, Download Again, Remove.
* **Options** (the sidebar on the right): save folder, quality, audio only, subtitles, title filter (e.g. `lesson|blues`), minimum length, upload date, a maximum number of new videos, and a browser login for members-only lessons.
* **Settings** (⌘,): shows the built-in tools and their versions, with an **Update yt-dlp** button.

Files go to `~/Movies/Guitar Tutorials/<Channel>/…`. Playlists are numbered in lesson order and channels are dated. Each MP4 has chapters, artwork and the description (which usually links the tabs). Lessons you already have are skipped automatically.

## How it's built

* `Core/Core.swift`: link recognition, options and the yt-dlp command line.
* `Core/ProcessRunner.swift`: finds the built-in tools, runs them, and streams their output line by line.
* `Scripts/fetch-tools.sh`: downloads and verifies the tools that are embedded in the app.
* `Core/Models.swift`: the download queue, each job's live state, and tool management.
* `Views/`: the window, the cards, the options sidebar, the sheets and Settings.

The App Sandbox is off so the app can run its tools and write to your Movies folder.

## Building it yourself

You need Xcode 16 or later. Run `./build.sh`, or `./build.sh --universal` for all Macs. Alternatively, open `GuitarDownloader.xcodeproj` and press ⌘R. The first build downloads and verifies the tools (`Scripts/fetch-tools.sh`).
