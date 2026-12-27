<div align="center">

# IPTV Player

Watch your IPTV subscription on the TV, phone or computer — with a proper
remote-friendly interface.

**Android TV • Android phone • macOS • Windows • Linux**

[**Download the latest release →**](https://github.com/abdelaziz-mahdy/iptv_player/releases/latest)

</div>

---

> **Updates are paused.** Version 1.1.0 is the last release for now. The app
> stays free to download and keeps working, and you are welcome to fork it.

> This app comes with **no channels and no content**. You bring your own
> playlist from whichever provider you already subscribe to.

## Screenshots

### Android TV / desktop

| Home | Live TV |
|---|---|
| ![Home on TV](docs/screenshots/tv/01-home.jpg) | ![Live TV](docs/screenshots/tv/02-live.jpg) |

| Movies | Series |
|---|---|
| ![Movies](docs/screenshots/tv/03-movies.jpg) | ![Series](docs/screenshots/tv/04-series.jpg) |

### Phone

| Home | Movies | Search |
|---|---|---|
| ![Home on phone](docs/screenshots/phone/01-home.jpg) | ![Movies on phone](docs/screenshots/phone/03-movies.jpg) | ![Search on phone](docs/screenshots/phone/06-search.jpg) |

## Getting set up

### 1. Download

Get the file for your device from the
[latest release](https://github.com/abdelaziz-mahdy/iptv_player/releases/latest),
under **Assets**:

| Your device | File ending in |
|---|---|
| Android phone or TV | `.apk` |
| Mac | `-macos.zip` |
| Windows | `-windows-x64.zip` |
| Linux | `-linux-x64.tar.gz` |

You can ignore the `.aab` file and the source code downloads.

### 2. Install

<details>
<summary><b>Android phone</b></summary>

Open the `.apk`. If Android asks, allow your browser or file manager to install
apps, then tap **Install**.

</details>

<details>
<summary><b>Android TV</b></summary>

Either:

- install the free **Downloader** app from the Play Store and enter the address
  of the release page, or
- copy the `.apk` to a USB stick and open it with a file manager on the TV.

</details>

<details>
<summary><b>Mac</b></summary>

Unzip the file and move the app, `noor_iptv`, to **Applications**. The app isn't
registered with Apple, so macOS blocks it the first time:

1. Open the app once and close the warning.
2. Go to **System Settings → Privacy & Security** and scroll down to
   **Security**.
3. Click **Open Anyway**, then confirm.

You only do this once.

</details>

<details>
<summary><b>Windows</b></summary>

Right-click the `.zip`, choose **Extract All**, and run `noor_iptv.exe` from the
extracted folder. If Windows shows a blue "protected your PC" window, click
**More info → Run anyway**.

</details>

<details>
<summary><b>Linux</b></summary>

Make a new folder, extract the archive into it, and run `noor_iptv`.

</details>

### 3. Add your playlist

Open the app, go to **Playlists → Add playlist**, and choose what your provider
gave you:

| You have | Choose |
|---|---|
| A server address, username and password | **Xtream Codes** |
| A playlist link, often ending in `.m3u` or `.m3u8` | **M3U URL** |

If you have both, choose Xtream Codes: it brings in movies and series as well as
live TV. An M3U link adds live TV only.

Everything then appears under its own tab.

## Common questions

**The Android update won't install.**
If you have version 1.0.3 or older, uninstall it first, then install the new one
and add your playlists again. This is needed only once.

**Where do I get channels?**
From an IPTV provider you subscribe to. The app has none of its own and can't
recommend any.

**Nothing shows up, or a channel won't play.**
Check that your subscription is active and isn't already in use on another
device, since many providers allow only one at a time. Then open **Playlists**
and choose **⋮ → Refresh now**.

**Is there a TV guide? Can I load a playlist from a file?**
No. Playlists have to come from a link or an Xtream Codes login.

**Can I watch in 4K?**
4K channels and movies play, but Android shows them at 1080p for now.

**Is there an iPhone or web version?**
No, and none is planned.

## What it does

- **Live TV, movies and series**, organized by your provider's own categories.
- **Picks up where you left off.** Movies and episodes remember your position,
  even if the app is closed or the TV kills it in the background. Finished items
  drop out of Continue Watching on their own.
- **Finds things fast.** Search across everything, jump to a letter in long
  channel lists, and the categories you actually use float to the top.
- **Favorites** for the channels and titles you keep coming back to.
- **Built for a remote.** Every screen works with the arrow keys, with a clear
  outline so you always know where you are.
- **Plays almost anything.** A wide range of video formats, with subtitles and
  audio languages to choose from when a video has them.
- **Recovers by itself.** If the picture freezes, the player reopens the video at
  the same spot.
- **Readable for everyone.** Larger text, reduced motion, a high-contrast theme
  and full right-to-left support with Arabic.

## Contributing

Updates are paused, so issues and pull requests may not get an answer. Forks are
welcome — see [docs/DEVELOPING.md](docs/DEVELOPING.md) to build and run the app
locally.

## License & disclaimer

Released under the [MIT License](LICENSE).

This application does not provide, host, or distribute any media. It is a player
for playlists supplied by the user. Ensure you have the right to access any content
you load.
