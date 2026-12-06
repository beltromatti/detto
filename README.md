# Detto

Detto is a local dictation app for Apple silicon Macs. It shows a draft near the cursor while you speak, then inserts the finished text into the editor where you started. Audio recognition runs with Parakeet Ultra on Core ML. On macOS 26 with Apple Intelligence enabled, Detto can also organize and refine the draft on-device.

## Download

[Download the latest notarized installer](https://github.com/beltromatti/detto/releases/latest). Open the DMG and drag Detto into Applications. Apple silicon and macOS 14 or later are required.

## Dictate

| Shortcut or control | Action |
| --- | --- |
| Hold Fn / Globe, then release | Record while held and insert on release |
| Tap Fn / Globe, speak, tap again | Start and finish hands-free dictation |
| Stop button | Finish and insert |
| Esc | Cancel the recording |

Hands-free recording stays open through pauses. The floating draft stays out of the way of the active editor. If the editor or selection changes, Detto keeps the result ready to copy.

The **Contesto** panel keeps your writing preferences and project names, with optional settings for individual apps. Use **Dizionario** to add names or review spelling corrections. The interface is available in English and Italian. Detto uses the Mac’s preferred language and falls back to English when that language is unavailable. Speech recognition detects 25 languages automatically, independently of the interface. You can switch between supported languages without changing a setting.

| English voice command | Italian voice command | Result |
| --- | --- | --- |
| “Detto, notes…” | “Detto, appunti…” | Organize your thoughts as notes |
| “Draft an email…” | “Scrivi un’email…” | Draft an email |
| Select text, then say “Detto, rewrite…” | Select text, then say “Detto, riscrivi…” | Rewrite the selected text with Apple Intelligence |

## Mac requirements

- Apple silicon with macOS 14 or later
- macOS 26 for Liquid Glass and optional Apple Intelligence refinement
- Microphone access to record. Accessibility access enables insertion and cursor-relative positioning. Some keyboard configurations also need Input Monitoring for the global Fn shortcut.

If macOS opens the emoji picker or changes input sources when you tap Globe, set the Globe key action to **Do Nothing** in Keyboard settings. Detto also offers **Control–Option–Space**. [Apple Keyboard settings](https://support.apple.com/en-mn/guide/mac-help/-kbdm162/mac)

Audio stays in memory during the session. If enabled, local history keeps up to 60 text results. Detto reads a text selection only after an explicit rewrite command and checks it again before replacing it.

## Build and install

Use an Apple silicon Mac with Xcode 26, Swift 6.2 and Python 3.11 or later.

```sh
git clone https://github.com/beltromatti/detto.git
cd detto
Scripts/build-app.sh "$PWD/dist"
open "$PWD/dist/Detto.app"
```

The build script downloads a pinned model revision, verifies its files and includes the model in the bundle. You can move Detto into Applications or build a disk image with `Scripts/build-dmg.sh "$PWD/dist/Detto.app" "$PWD/dist/Detto.dmg"`.

The build keeps the model in `local/models/`, SwiftPM build files and dependency caches in `.build/`, and the app and disk image in `dist/` when you use the paths above. These directories are ignored by Git.

For distribution, both scripts accept a `DETTO_SIGNING_IDENTITY` environment variable. The disk image script can submit, staple and validate the image through a configured `DETTO_NOTARY_PROFILE`. Supply signing and notarization credentials through your local signing environment. [Apple notarization workflow](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow)

## How the draft works

Detto decodes overlapping audio windows while recording and runs a final recognition pass when you stop. The live draft can revise recent words as new audio arrives. Each window uses automatic recognition with no language hint. A clear pause gives Detto a fresh acoustic context when adjacent phrases are in different languages. The final pass trims quiet lead-in and tail audio while keeping pauses within the utterance. A local editorial pass can apply your app context and dictionary, format notes, draft messages or rewrite selected text. [Parakeet Ultra Core ML](https://huggingface.co/FluidInference/parakeet-ultra-coreml) · [Apple Foundation Models](https://developer.apple.com/documentation/foundationmodels)

The compact, non-activating panel and one-key start are informed by the public flows shown by Wispr Flow, Superwhisper, Typeless and Willow. Detto keeps a visible draft through the session so a spoken correction can be reviewed before insertion. [Wispr Flow](https://docs.wisprflow.ai/articles/1790396454-move-and-dock-the-flow-bar-on-desktop) · [Superwhisper](https://superwhisper.com/changelog) · [Typeless](https://www.typeless.com/help/release-notes/macos/voice-superpowers) · [Willow](https://help.willowvoice.com/en/articles/10876920-dictating-with-willow-voice)

## Translate the interface

Add a `Resources/<language>.lproj/Localizable.strings` file using the English keys. Optionally add an `InfoPlist.strings` file with the microphone permission message. The build picks up new localization directories automatically, and untranslated strings fall back to English. Run `python3 Scripts/check-localizations.py` to validate the tables. Interface translations do not affect speech recognition or spoken commands.

## Verify a build

```sh
dist/Detto.app/Contents/MacOS/Detto --self-check
dist/Detto.app/Contents/MacOS/Detto --locale-check
dist/Detto.app/Contents/MacOS/Detto --compose-check
dist/Detto.app/Contents/MacOS/Detto --live-check \
  dist/Detto.app/Contents/Resources/Models/parakeet-ultra-coreml sample.aiff
```

The composer check uses Apple Intelligence when available. The live check feeds a file in quarter-second increments and measures recognition from supplied audio. It excludes microphone startup and UI rendering.

See [third-party notices](THIRD-PARTY-NOTICES.md) for attribution and component licenses.
