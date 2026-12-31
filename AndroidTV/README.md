# AniNext TV

Plays the stream you pick in AniNext on your Android TV or Google TV. The TV loads the video itself, so your iPhone or
iPad can sleep. Where you stopped goes back to AniNext.

**Experimental.** It needs an AniNext version with Settings → Video player → Play on TV.

## Install

It isn't in the Play Store, so it is installed from its APK file:

1. On the TV, install an app that can fetch a file from an address, for example Downloader.
2. Allow that app to install unknown apps: Settings → Apps → Security & restrictions → Unknown sources. Some TVs name it differently.
3. Type `github.com/goon-123/AniNext/releases/download/tv1/tv.apk` there, install it and open **AniNext TV**.

## Connect

1. Put the iPhone or iPad on the same Wi-Fi as the TV.
2. Point its Camera at the code on the TV and tap "Open in AniNext". Allow the local network when iOS asks.
3. Pick an episode, choose the TV above the streams, and tap a stream.

To have AniNext turn the TV on and open the app by itself, use "Show a code on the TV" in Settings → Video player →
Play on TV, and type the six characters once.

## Good to know

- Left and right skip 10 seconds, OK pauses. Audio and subtitles are in the player's controls.
- What a TV can play depends on its hardware. DTS and TrueHD sound often need a receiver. Choose another stream if one doesn't play.
- Only people with the code can play something on the TV. "Disconnect every device" makes a new code.
- Downloads and torrents without a streaming service can't be sent.

## Build

`./gradlew assembleRelease` with JDK 17 and the Android SDK, or the "AniNext TV" workflow. `./gradlew testDebugUnitTest` runs the tests
without a TV; `./gradlew connectedDebugAndroidTest` plays a made-up video on an emulator. [PROTOCOL.md](PROTOCOL.md) describes the connection.

The tag `tv<versionCode>`, pushed or made with a prerelease on GitHub's website, publishes a test download, with `releases/tv<versionCode>.md` as its text. Change the address above with it.

An APK only updates one that was signed with the same key. Give the workflow the secrets `ANINEXT_TV_KEYSTORE_BASE64`,
`ANINEXT_TV_KEYSTORE_PASSWORD` and `ANINEXT_TV_KEY_ALIAS` to use the project's own; without them each build has another.
