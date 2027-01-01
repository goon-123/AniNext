# AniNext TV

Plays the stream you pick in AniNext on your Android TV or Google TV. The TV loads the video itself, so your iPhone or
iPad can sleep. Where you stopped goes back to AniNext.

**Experimental.** It needs an AniNext version with Settings → Video player → Play on TV.

## Install

It isn't in the Play Store, so it is installed from its APK file:

1. On the TV, install an app that can fetch a file from an address, for example Downloader.
2. Allow that app to install unknown apps: Settings → Apps → Security & restrictions → Unknown sources. Some TVs name it differently.
3. Type the address shown on [AniNext's website](https://goon-123.github.io/AniNext/#tv) there, install it and open **AniNext TV**.

## Connect

1. Put the iPhone or iPad on the same Wi-Fi as the TV.
2. Point its Camera at the code on the TV and tap "Open in AniNext". Allow the local network when iOS asks.
3. Pick an episode, choose the TV above the streams, and tap a stream.

AniNext then offers to turn the TV on and open the app by itself: tap "Set up" and type the six characters the TV shows. Later it is in
Settings → Video player → Play on TV. The TV must stay on the network in standby; some have a setting for that, such as "Quick start" or "Network standby".

## Good to know

- Left and right skip 10 seconds, OK pauses. Audio and subtitles are in the player's controls, chapters at their top. AniNext has a remote too, with
  speed, audio, subtitles and the keys of the TV's own remote.
- A file with several languages starts in the one chosen in AniNext (Settings → Video player → Play on TV), English at first.
- The TV's own player goes first. What it can't play goes on in VLC, for example 10-bit H.264 and DTS sound. "Use VLC" changes it by hand. VLC uses the
  TV's processor for these files: a 4K one may stutter on a slow TV. It doesn't show subtitles picked in AniNext for a WMV file.
- Only people with the code can play something on the TV. "Disconnect every device" makes a new code.
- Downloads and torrents without a streaming service can't be sent.

## Build

`./gradlew assembleRelease` with JDK 17 and the Android SDK, or the "AniNext TV" workflow. `./gradlew testDebugUnitTest` runs the tests
without a TV; `./gradlew connectedDebugAndroidTest` plays a made-up video on an emulator. [PROTOCOL.md](PROTOCOL.md) describes the connection.

The tag `tv<versionCode>`, pushed or made with a prerelease on GitHub's website, publishes a test download, with `releases/tv<versionCode>.md` as its text. The website offers the newest one by itself; the link it falls back on is in `website/index.html`.

An APK only updates one that was signed with the same key. Give the workflow the secrets `ANINEXT_TV_KEYSTORE_BASE64`,
`ANINEXT_TV_KEYSTORE_PASSWORD` and `ANINEXT_TV_KEY_ALIAS` to use the project's own; without them each build has another.

## Licenses

AniNext TV, everything in this folder, is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by
the Free Software Foundation, either version 3 of the License, or (at your option) any later version. It comes without any warranty. The text is in
[LICENSE](LICENSE). This is for the TV app only: AniNext for iPhone and iPad is a separate program, and its code isn't in this folder.

The second player is [libVLC](https://code.videolan.org/videolan/libvlcjni) by VideoLAN, from the package `org.videolan.android:libvlc-all`, unchanged; its source is
there. VideoLAN publishes it under the LGPL 2.1, but it is built with parts under the GPL (version 2 or later), such as x264 and libdvdread. The other parts are Media3,
OkHttp and ZXing (Apache 2.0), and ass-media with libass.
