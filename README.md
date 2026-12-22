# Quick Shot Guide

> **This project is unmaintained.** Lunar Pebble LLC stopped work on Quick Shot Guide in December 2026. The code is shared as it was left: unfinished, with known problems and no support. Issues and pull requests may not be answered. You are welcome to fork it.

Quick Shot Guide turns screenshots and spoken captions into short how-to guides, exported as PDF or PowerPoint. There is a Mac menu bar app and an iPhone and iPad app. Both are written in Swift and share one package, `QuickShotGuideKit`.

It is free. There is no purchase, account or subscription. The app makes no network calls of its own; dictation, text reading and caption cleanup use Apple's on-device frameworks.

## What you need

- A Mac with Apple silicon and macOS 26 or later
- Xcode 27 or later
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`)
- iOS or iPadOS 26 or later for the mobile app

There is no ready-made download. You build it yourself.

## Build it

```sh
Tools/make-local-xcconfig.sh   # once: uses your own Apple Development identity
Tools/build.sh                 # builds the Mac app
Tools/build.sh test            # builds it and runs its tests
```

To run it on a device, change the bundle identifiers in `project.yml` to your own.

The Mac app asks for Screen Recording and Microphone access.

## What's inside

| Folder | What it holds |
|---|---|
| `Packages/QuickShotGuideKit` | Guide model, caption rules, page layout, PDF and PowerPoint writers |
| `QuickShotGuide` | The Mac app |
| `QuickShotGuideMobile` | The iPhone and iPad app |
| `QuickShotGuideHelper`, `Agent` | A helper that lets an AI assistant read your guides |

## License

The code is under the MIT License; see `LICENSE`.

The bundled fonts (Inter, Source Serif 4 and IBM Plex Mono) are under the SIL Open Font License. Their license files are next to the fonts.

The license covers the code. It does not cover the Lunar Pebble name or logo, which stay with Lunar Pebble LLC.

Quick Shot Guide is not affiliated with or endorsed by Apple.
