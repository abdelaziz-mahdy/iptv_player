# Changelog

All notable changes to IPTV Player are documented here.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [1.1.0] - 2026-12-27

### Added
- Posters and episodes show the time left; finished ones are marked Watched.
- Search finds live channels too, not only movies and series.
- The top bar shows the full name of the open category, which the side list
  cuts short.
- Pick subtitles and the audio language in the player, when a video has them.
  Subtitles start off; Settings has one switch to show them when available.
- Each playlist has a ⋮ menu: Refresh now, or Delete playlist.
- Hold OK on a Continue Watching card to remove it.
- A half-watched movie's button says "Resume · 1h 45m left".
- The Home banner features a different movie each day.

### Changed
- On Android, 4K videos show at 1080p for now, because skipping in full 4K
  could freeze the picture.
- Your last 5 groups in Live TV, Movies and Series sit under a "Recent" heading,
  and the group you pick stays where it was in the list.
- Favorites list the newest first, and favorite movies show your progress.
- Movies and episodes no longer stall on providers that slow each connection
  down after the first minutes: the player reconnects by itself without
  stopping the picture.
- The player's speed badge shows KB/s and MB/s, the same units as download
  speeds, instead of Kbps and Mbps.
- When the picture freezes, the player reopens the video at the same spot by
  itself. You only see Retry if it freezes again right after.
- On Android the player has no on-screen volume; use the remote.
- "My List" is now called Favorites, with a heart, like everywhere else.
- On a TV, posters show a heart only for favorites.
- Home shows up to 30 movies and 30 series; the full lists are in their tabs.

### Removed
- The "HD" badge on every stream, which did not reflect the real quality.
- The colorblind-safe switch and caption style settings, which had no effect.

### Fixed
- Picking another category starts at the top of its list, not partway down.
- The Settings button is no longer cut off at the bottom of a 1080p TV.
- A resumed movie or episode no longer sometimes starts over without sound, or
  hangs while jumping to where you left off.
- Channels no longer open to a black picture with sound after the app has
  been in use for a while.
- Waking the TV with a channel open brings the picture back, instead of
  sometimes leaving a black screen.
- A series the provider lists twice shows each episode once, with its real
  episode number.
- Skipping forward or back is much less likely to freeze the picture.
- The app no longer closes by itself when the TV wakes up with a video open.
- Retrying or switching videos quickly no longer leaves old players running,
  which made the TV slow and could close the app.
- On a series page, pressing Right on the last season or Left on the first
  one no longer jumps to episode 1 or the Back button.
- On a series page, moving up or down into the seasons lands on the season
  you are viewing, and Left or Right on an episode no longer jumps to the
  Back button.
- Play on the Home banner starts the movie instead of opening its details.
- The Home banner title and the Synopsis heading use the app's font and size.
- Continue Watching no longer lists items removed from the playlist.
- Deleting a playlist also removes its channels, movies, series and progress.
- In Arabic, labels that stayed in English are translated.
- Movie and series titles no longer overflow their poster on a TV.
- Sound no longer drops out on the TV.
- Resuming no longer starts on a black screen.
- Play picks the episode after the last one you watched; finished shows say Watch again.
- Closing a video no longer freezes the TV.
- **Videos no longer turn black after the TV wakes from standby.** A video left
  open when the TV went to sleep could jam the TV's video decoder, and every
  video after it stayed black while the TV slowed down. The player now stops
  when you leave the app or the TV sleeps, and picks up where you were when you
  come back. If the picture does freeze, the player says so and offers Retry.
- On a slow connection, movies and episodes no longer freeze every few seconds:
  after a stall they load 30 seconds ahead first, and show how far along that is.
- M3U playlists import from the typed URL, with their groups.
- In Arabic, screens with a top bar and dialogs open instead of failing.
- A video no longer stops and restarts in a loop when its buffer is already full.
- **The remote no longer gets stuck in the player on the first or last episode.**
  With no previous (or next) button, pressing right or left from play/pause made
  the highlight vanish and every button stop responding until the controls
  faded out. The same happened on the first and last channel of a group, and
  when pressing up from the seek bar.

## [1.0.3] - 2026-09-07

### Added
- **View logs** under Settings → Troubleshooting. When something fails on a TV
  or phone there is now somewhere to see why, and to copy or share it, instead
  of needing a computer and a cable.

### Fixed
- **The dead space above the title on phones is gone.** Every section — Live TV,
  Movies, Series, Favorites, Search — had an empty band between the app bar and
  its heading.
- **Failed imports now say what went wrong.** "Failed to import playlist" was
  all you ever got, whatever the cause. It now tells you if the server could not
  be reached, was not found, timed out, or rejected your username and password —
  and for the most common case, that a `https://` address often needs to be
  `http://` instead.
- **Logs are actually saved now.** They were being buffered and never written to
  disk, so the log file was empty exactly when it was needed.

## [1.0.2] - 2026-09-07

### Fixed
- **Poster grids no longer clip the bottom of a tile.** At some window and
  screen widths the last line of a poster's title was cut off — 15 px on a
  desktop window, 17 px on a phone — because the tile height was derived from
  its width. Movies, Series and the phone category pages are all affected.
- The **"IPTV Player" wordmark** beside the navigation rail was cut off at the
  left edge on TV and desktop; it now fits the rail.

## [1.0.1] - 2026-09-07

### Changed
- The Play button on a series now **says which episode it will play** — e.g.
  "Resume S1E5" or "Play S2E1" — instead of a bare "Play". It picks up where
  you left off, and that is not always the newest episode: if you go back and
  rewatch part of an earlier one, Play continues *that* one. The button now
  tells you before you press it.

### Fixed
- **macOS and Linux downloads are now published.** The 1.0.0 release only
  produced Windows and Android builds — the macOS and Linux jobs failed, so
  those downloads were missing entirely.

## [1.0.0] - 2026-09-07

### Added
- Movie and series pages now show the **full details the provider has**: plot,
  cast, director, genre, country, rating, release year and runtime. Movies
  previously showed no description at all.
- Episode lists now show each **episode's own description**.
- The player now shows a **loading spinner** while a stream is opening or
  re-buffering, so a slow provider no longer looks like a frozen screen.
- When a stream cannot be played, the player now **explains why** — server
  unreachable, no longer available, refused by the provider — with a Retry
  button, instead of showing a black screen.
- A **Recently Viewed** category now appears first in Movies, Series, and Live,
  so what you just watched is one click away.
- Each category and channel group shows its **item count** on the right.
- The player now has **Previous / Next** buttons: skip between channels in the
  same group while watching Live, and between episodes in the same season while
  watching a series.
- Episode lists now show **how much of each episode you've watched** — a
  progress bar for partially watched episodes and a checkmark for finished
  ones, updated as soon as you come back from the player.
- A **Jump to letter** button on Live, Movies and Series: pick a letter and the
  list jumps to the first title starting with it, instead of scrolling through
  thousands of items with the remote.

### Changed
- **Every section now has the same header.** Favorites and Search drew their
  titles differently from Live, Movies and Series, so the top of the screen
  shifted as you moved between tabs.
- Empty screens now explain themselves with an icon and a line of text instead
  of a bare sentence, and every spinner is the app's own colour — Home's was
  stock purple.
- **Channel groups and categories no longer feel randomly ordered.** The groups
  you actually open are pinned in a block right under "All", most recent first,
  and everything else follows in the provider's own order. A pinned group is not
  repeated further down the list.
- Live, Movies and Series now **open on the group you were last in**, with the
  highlight already on it, instead of resetting to "All" every launch.
- **Recently Viewed no longer runs out.** Live, Movies and Series each keep their
  own history of 20, so a run of movies can no longer push every channel out of
  Live's Recently Viewed (and vice versa).
- Posters, backdrops and channel logos are now **cached on the device** — they
  no longer reload every time you scroll past them.
- **Text on TV is bigger.** Channel names, numbers and category counts were sized
  for a phone in your hand and were hard to read across a room.
- The app now keeps **three days of diagnostic logs** (previously seven) and
  records what the video engine reports, so a problem you hit yesterday can
  still be looked into today.

### Fixed
- **"Reduce motion" now actually reduces motion.** The setting was read by
  nothing — every button still zoomed when it took focus.
- **Screen readers speak your language.** Season numbers, episode names, the
  player's skip/back/audio buttons and the favorite heart were announced in
  English even with the app set to Arabic.
- The favorite heart on a poster is now easier to hit on a touch screen.
- **The player's buttons are reachable again.** With the controls showing, left
  and right moved between play/pause, skip and mute as expected — instead they
  seeked and pulled the highlight back onto the seek bar every time.
- **Live channels no longer freeze on a still picture while the sound keeps
  playing.** The audio engine the app asked for could start its clock from the
  wrong point on live streams, leaving the video permanently "in the future";
  the app now uses the player's own default engine.
- **Movies opened from Favorites now play.** They were handed to the player
  without a stream address, so playback failed with "invalid or unsupported
  media" while the same movie played fine from the Movies tab.

### Changed
- **Playback now uses a single engine (MDK) on every platform.** On Android TV
  the decoder writes straight into the display layer, so 4K plays at the
  panel's own resolution and frame rate. The app is also ~40 MB smaller.
- Left / right on the remote now **skips 10 seconds straight away** while the
  controls are hidden, instead of only waking them up first.
- **Next** in a series now continues into the **following season** when you
  finish the last episode of one, rather than stopping there.
- Videos now keep their **correct shape** on TV — widescreen films are no
  longer stretched to fill the screen.
- Moving **left to the side menu** now works from the first item of any row.
  Previously the menu could only be reached when every row happened to be
  scrolled fully to the left. On Movies and Series, left from the first column
  lands on the **category list** first, as it should, instead of skipping
  straight past it.
- Playback on Android now uses the **mpv engine** (media_kit): noticeably
  smoother frame pacing on TV hardware, with a corruption-free picture on
  TVs with PowerVR graphics.
- **4K videos now play at full quality and full smoothness on TV** — decoded
  frames go straight from the hardware decoder to the screen, so 4K content
  plays at its native resolution and frame rate (previously it was downscaled
  and still stuttered). Returning to a video after switching apps shows the
  picture again reliably.
- On the player, the seek bar now moves **10 seconds per D-pad press** instead of
  jumping large chunks.
- The player's volume slider is hidden on TV (volume is controlled by the remote);
  the mute button stays.

### Fixed
- **Favorites now survive provider catalog updates** — when your provider
  re-numbers its content, a favorite no longer plays the wrong item or breaks;
  it finds the same title again and quietly fixes itself. Favorites for
  content the provider removed are hidden (and come back if the content does).
- The **Play button on series details now continues where you left off** —
  it picks the episode you're part-way through (or the next unwatched one)
  instead of always starting from the first episode.
- Details pages **no longer invent a synopsis** when the provider doesn't
  have one — they now say so honestly, in English and Arabic.
- On the player, **D-pad focus no longer gets stuck in the seek bar** —
  up/down move between controls; left/right still seek 10 seconds.
- Pressing **down on the seek bar no longer jumps the video back 10 seconds**
  on its way out — it now only moves to the controls below.
- Opening a movie or episode from **Continue Watching now resumes at the right
  position** on Android (it used to restart from the beginning). Resume is now
  applied when the stream loads, making it reliable on slow connections too.
- In Arabic, the app now shows its current name (**مشغل IPTV**) instead of the
  old one, and the **My List** button and Favorites hint are translated.
- In Arabic, the side menu is now **reachable with the D-pad** — focus
  navigation used to assume a left-to-right layout.
- Continue Watching now remembers where you left off even if you exit from the
  Home button or the app is closed in the background.
- Continue Watching shows the **series poster, name, and season/episode**
  (e.g. "S3 · E12") for episodes you're part-way through — they used to appear
  as blank tiles.
- Continue Watching now shows **one card per series** (the most recent episode)
  instead of a separate card for every episode you've watched.
- Series opened from Search or the Movies/Series grids now load their seasons
  and episodes (previously they could show as empty).
- Series added to Favorites now appear in the Favorites list.
- Series details no longer list **empty seasons** — some providers advertise
  related shows as extra seasons with no episodes in them; only seasons that
  actually have episodes are shown now.
- Backing out of a video while it is still buffering no longer **loses your
  resume point**.
- Finishing a movie or episode now marks it **watched**: it leaves Continue
  Watching and replays from the beginning next time, instead of "resuming"
  at the last few seconds.
- The focus highlight no longer covers the edge of the item it's on.
