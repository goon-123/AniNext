# Cloudstream sources in AniNext: research and plan

Status 2027-01-02: researched and drawn, nothing built. Waits for the owner's choice of design and of the license.

## How others do it on iPhone
Every iPhone app found that really runs Cloudstream extensions (`.cs3`) uses the same three parts: an embedded OpenJDK "Zero" (an interpreter, so iOS allows it), a conversion of the extension's Android code to Java code, and Cloudstream's own library with stand-ins for Android.

| Project | License | Use to us |
|---|---|---|
| [SkyStream](https://github.com/akashdh11/skystream) (`packages/cs3_engine`) | GPL-3.0 | The engine itself. About 26,700 lines, own tests, one JSON protocol: hello, loadPlugin, providers, mainPage, search, load, loadLinks, openSettings, webReply, cancel, memory. Best maintained. |
| [Cloudstream for iOS](https://github.com/senkuboy0-cyber/Cloudstream-for-ios) | says Apache-2.0, contains GPL-3.0 code | SwiftUI like AniNext. Its bridge to that engine is about 2,700 lines of Swift and Objective-C. Treat as GPL-3.0. |
| [Yorin](https://github.com/yorinapp/yorin) | Apache-2.0 | SwiftUI. Its notes on memory, waiting times and loading an extension only when used. |
| [Kototoro](https://github.com/Kototoro-app/Kototoro) | Apache-2.0 | iOS 26 preview. Ideas, and a screen test with the Internet Archive extension. |
| [Streamlah](https://github.com/Latrixz/streamlah), [Zeus](https://github.com/sezkc16/zeus) | GPL-3.0 | Use SkyStream's engine too. Streamlah lists its licenses well. |
| [AnymeX bridge](https://github.com/alahlko/AnymeXExtensionRuntimeBridge), [NuvioTVOS](https://github.com/david325345/NuvioTVOS), [Nuvio Enhanced](https://github.com/luqmanfadlli/NuvioMobile-Enhanced) | GPL-3.0 and others | Same idea in Flutter, for Apple TV, or only some sources. No gain for us. |
| [Mangatan](https://github.com/1Selxo/Mangatan) | GPL-3.0 | No Cloudstream. Runs Mihon and Aniyomi packages on iPhone with the same embedded Java runtime. Its lesson: load that runtime only on first use (`dlopen`), because linking it slows every start of the app. Its IPA is 140 MB. |
| [Zangetsu](https://github.com/Spyou/Zangetsu) | GPL-3.0 | No. Its README says that Cloudstream extensions can't be loaded on iOS. |
| VyseTV | unknown | No public code found. |

## Choice
SkyStream's engine, with a Swift bridge written for AniNext. AniNext's own manga runtime was measured as an alternative: Cloudstream's library and what it stands on name about 560 platform classes and 2,629 methods, of which the runtime knows at most 274 and 1,637. Possible, but far more work, and it needs the same library.

- **License:** Cloudstream's library is GPL-3.0, and no way of running its extensions avoids it. AniNext has no license file today. It would have to be put under GPL-3.0. The OpenJDK part is GPL-2.0 with the Classpath Exception; its `symbol_keeper.cpp` is AGPL-3.0.
- **Size:** about 10 MB more in the IPA (signed program code has to be in it). About 60 MB (class files and engine) can be downloaded once, when somebody turns Cloudstream on.
- **Playing:** many links need request headers. The external players can't take them (`ExternalVideoPlayer.needsProxy`), so AniNext needs its own player. Two engines behind one set of controls, as [Yorin](https://github.com/yorinapp/yorin/blob/main/docs/media-mpv-ios.md) does it (Swift, Apache-2.0, so its code can be reused with the notice):
  - AVPlayer for HLS and MP4. Less battery, AirPlay, small window.
  - [MPVKit](https://github.com/mpvkit/MPVKit) for MKV, WebM and styled (ASS) subtitles, and when AVPlayer can't open a stream. Only the product "MPVKit" (LGPL-3.0), never "MPVKit-GPL" by accident. No AirPlay and no small window there. Yorin estimates 50 to 70 MB more in the app; to be measured. Needs its network through a local proxy, as its TLS has no list of trusted certificates.
  - MPVKit's readme calls itself a learning project and points to [AetherEngine](https://github.com/superuser404notfound/AetherEngine) (LGPL-3.0). That one needs Xcode 27 and iOS 17.4; AniNext builds with Xcode 26.0 for iOS 17.0. To look at again later.
  - No DRM.
- **Lists:** AniNext ships none. For tests: Cloudstream's own list, https://raw.githubusercontent.com/recloudstream/extensions/master/repo.json (Dailymotion, Internet Archive, Invidious, Twitch, YouTube).
- **Website checks:** the same rules as for manga sources (AGENTS.md). A `solve` request opens the website for the person and is never answered by AniNext.

## Steps, each one a build to try
1. **Engine trial.** Engine and bridge in the app, a plain test page, the Internet Archive extension: open a row, search, open a title, get a link. Measures start time, memory and waiting on a real iPhone. Decides whether the rest is worth it.
2. **Player** in the app, with headers, sound, subtitles, server switch, AirPlay and a small window (AVPlayer). MKV and styled subtitles through MPVKit in the same step if its size is accepted. Useful without Cloudstream too: add-on, TorBox and news videos can then play in AniNext.
3. **Lists and sources:** add a list, install with the checksum checked, update, turn off, settings, health. Kept in sync and backups.
4. **Browse:** the "Your sources" row in Explore, a source's page, a title's page linked to AniList.
5. **Streams:** results in the existing sheet, the match with a title remembered, progress counted.

## Not known yet
Speed and memory on a real iPhone next to AniNext. Others give the engine up to 512 MB, and report up to a minute until all links are there. The engine was read, not run. Which community extensions work is untested.

Mockups: page "Cloudstream" of the owner's canvas "AniNext redesigns".
