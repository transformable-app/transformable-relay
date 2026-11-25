# Relay

Share an iPhone screen and app audio with a Google Cast TV over local Wi-Fi.

Built with React Native, React, Swift, ReplayKit, and the Google Cast SDK.

Use [transformable.app](https://transformable.app) to start your own self hosted cloud.

## Build Details

| Build detail | Current configuration |
| --- | --- |
| Platform | iOS 17+. Targets configured for iPhone and iPad. |
| Stack | React Native **0.88.1**, React **19.3.0**, native Swift |
| Casting | Google Cast SDK **4.8.4**, Default Media Receiver |
| Capture | Separate ReplayKit broadcast extension |
| Standard video | **1920 × 1080**, up to **30 fps**, **6 Mbps**, H.264 Baseline |
| Low memory mode | **1280 × 720**, **2.5 Mbps**. Saved between broadcasts. |
| Audio | AAC stereo, **44.1 kHz**, app audio only |
| Streaming | Local HLS with **0.25-second** fragmented MP4 segments |
| App identifier | `com.transformable.relay` |
| Shared App Group | `group.com.transformable.relay` |

## Features

- **TV connection** – Select a TV with Google's native Cast button and Default Media Receiver.
- **Screen sharing** – Start a broadcast through Apple's system approval sheet, then switch between apps.
- **Video** – Share a fixed landscape canvas with orientation handling, aspect-fit video, and black borders.
- **App audio** – Share available app audio with silence during gaps. Microphone audio stays off.
- **Low memory mode** – Reduce video resolution and bitrate, with a saved setting for future broadcasts.
- **Sharing controls** – View connection status, start or stop sharing, and read inline instructions and error messages.
- **Catch up to live** – Seek to the receiver's live position without loading the stream again.

Playback across media apps, Sony playback, delay, and extension memory use require hardware tests.
The automated encoder tests use synthetic samples on macOS. They do not establish device compatibility.

## Screenshots

Save screenshots in `docs/` with the filenames in the comments.
Then remove `Add screenshot` and the surrounding `<!--` and `-->` markers from each cell.

| TV Connection | Screen Sharing |
| --- | --- |
| Add screenshot <!-- ![TV connection view](docs/relay-connection.png) --> | Add screenshot <!-- ![Screen sharing view](docs/relay-sharing.png) --> |

## Quick Start

Requirements:

- macOS with Xcode and the iOS SDK
- Node.js 22.11 or later and pnpm 10
- CocoaPods
- A physical iPhone with iOS 17 or later
- An Apple signing team with provisioning for the shared App Group
- A Sony TV with Google Cast support
- A Wi-Fi network that permits traffic between the iPhone and TV.

This repository targets iOS only. Expo Go cannot load the native extension.

To install and run the app:

1. Install the JavaScript dependencies.

   ```sh
   pnpm install --frozen-lockfile
   ```

2. Install the native dependencies.

   ```sh
   cd ios
   pod install
   cd ..
   ```

3. Open `ios/Relay.xcworkspace` in Xcode.
4. Select the **Relay** target.
5. Choose your signing team and a unique bundle identifier.
6. Select **RelayBroadcast** and choose the same team.
7. Set its identifier to the app identifier plus `.Broadcast`.
8. Add the same registered App Group to both targets under **Signing & Capabilities**.
9. Set `RELAY_APP_GROUP` to that group in both targets' build settings.
10. Select your physical iPhone as the run destination.
11. Start Metro in a separate terminal.

    ```sh
    pnpm start
    ```

12. Build and run the **Relay** scheme in Xcode.

The project uses `com.transformable.relay` and `group.com.transformable.relay` as defaults.
If your signing team cannot provision these identifiers, replace them in both targets.
The app reads the extension identifier from its bundle identifier automatically.

## Screen Sharing

### Start a broadcast

To share the screen:

1. Connect the TV and iPhone to the same Wi-Fi network.
2. Enable Do Not Disturb to hide notifications from the shared screen.
3. Open Relay.
4. Tap the Cast button beside **No TV connected**.
5. When iOS requests local network access, allow it.
6. Select your TV.
7. Tap **Start screen sharing**. Relay prepares the stream and opens the iOS approval sheet.
8. Select **Start Broadcast** in the iOS sheet.
9. Keep Relay open until its status shows **ON AIR**. TV playback starts automatically.
10. Switch between media apps and other apps.
11. When you finish, return to Relay.
12. Tap **Stop screen sharing**.

### Stop and restart

You can also stop the broadcast with the iOS recording indicator or Control Center.
The app's stop button asks the extension to stop through the shared App Group.
The extension checks that command every second.

If you cancel the iOS sheet, tap **Start screen sharing** to try again.
Each attempt prepares a fresh session. iOS requires approval for each broadcast.

## Settings

### Low memory mode

Low memory mode reduces the resolution from 1080p to 720p and the target video bitrate from 6 Mbps to 2.5 Mbps.
The app saves this setting for future broadcasts. Audio and frame rate stay the same.

To change the setting:

1. Stop screen sharing.
2. Turn on **Low memory mode** in Relay.
3. Start a new broadcast.

The smaller canvas uses about 56% fewer output pixels. The lower bitrate reduces the encoded stream buffer size.
The stream buffer limit stays at 6 MiB. Actual memory use and playback stability require hardware tests.

## Access Control

The app uses these controls:

- **Broadcast approval** – iOS requires approval for each new broadcast.
- **Local network access** – The iPhone and TV communicate directly over Wi-Fi. There is no cloud relay.
- **Stream access** – The TV fetches an unencrypted HTTP URL on port `8787` with a random token for each session.
- **Capture restrictions** – Protected content can appear blank or produce no app audio. Relay does not bypass capture restrictions.

Only clients with the session URL can fetch the stream. Use Relay on a trusted Wi-Fi network.

## Development

| Command | Purpose |
| --- | --- |
| `pnpm install --frozen-lockfile` | Install JavaScript dependencies from the lockfile. |
| `pnpm pods` | Install native dependencies with CocoaPods. |
| `pnpm start` | Start Metro for development builds. |
| `pnpm ios` | Build and run the Relay scheme through the React Native CLI. |
| `pnpm typecheck` | Run TypeScript checks. |
| `pnpm test` | Run JavaScript session tests. |
| `pnpm test:native` | Run native Swift tests. |
| `pnpm bundle:ios` | Build a standalone JavaScript bundle in `/private/tmp/relay-main.jsbundle`. |

### Automated tests

The native tests require macOS, AVFoundation, and permission to bind a local socket.
They encode synthetic video and audio, inspect the output tracks, and decode the generated video.
They also exercise the HTTP server, playlist sequence, byte ranges, CORS, and segment eviction.
Audio tests switch sample rates, channel counts, PCM formats, and silent screens within one broadcast.
They decode the resulting AAC track and test recovery after invalid audio buffers and timestamps.
The quiet-screen test pauses capture samples for eight seconds, then resumes with a different image.
It checks fragment durations and decodes the resumed image.

### Hardware tests

Run the [hardware test procedure](docs/hardware-test.md).
The target is ten minutes of casting across multiple apps, with repeated app switches and audible app audio.
Record your delay limit before the test.
Use a separate timer.
Save test observations outside the app.

Relay does not show diagnostic counters or test reports.
The 0.25-second segment duration does not establish the full screen-to-TV delay.

## iOS Build

Open `ios/Relay.xcworkspace` in Xcode and select the **Relay** scheme.
The project contains the **Relay** app and the **RelayBroadcast** extension.
Both targets require the same signing team and shared App Group.

### Release builds

To run a standalone device build:

1. Select the **Release** build configuration in Xcode.
2. Select your physical iPhone as the run destination.
3. Build and run the **Relay** scheme.

The React Native build phase bundles JavaScript into the app. Release builds run without Metro.

### Simulator builds

Build both iOS targets without signing:

```sh
xcodebuild -workspace ios/Relay.xcworkspace \
  -scheme Relay -configuration Debug -sdk iphonesimulator \
  -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath /tmp/relay-derived CODE_SIGNING_ALLOWED=NO build
```

The simulator can compile this app. It cannot establish the screen-sharing hardware milestone.

## Implementation

The React Native app connects to the TV and requests an iOS screen broadcast.
A native ReplayKit extension encodes the screen and available app audio.
The extension also serves HLS over Wi-Fi, so the host app can enter the background.
The TV uses Google's Default Media Receiver. No separate TV app is included.

### Project structure

| Path | Responsibility |
| --- | --- |
| `src/App.tsx` | Connection controls, capture approval, status, and inline guidance |
| `src/session.ts` | UI state calculations |
| `ios/Relay/RelayController.swift` | Cast session and live media loading |
| `ios/Relay/RelayBridge.swift` | React Native module and native buttons |
| `ios/RelayBroadcast/SampleHandler.swift` | ReplayKit lifecycle and shared status |
| `ios/RelayBroadcast/ScreenEncoder.swift` | H.264/AAC conversion and fragmented MP4 output |
| `ios/RelayBroadcast/HLSServer.swift` | Extension-owned Wi-Fi HTTP server |
| `ios/Shared` | Playlist, HTTP, and App Group data contracts |

### Media and memory

The extension keeps media in memory. It retains up to nineteen segments, including three outside the advertised playlist.
The storage limit remains 6 MiB.
It removes older, unadvertised segments first when retained media exceeds 6 MiB.
It stops if the advertised media still exceeds that budget. The encoder uses a limited pixel-buffer pool.

Each capture callback releases temporary objects before it returns.
A separate queue serves HTTP requests while the encoder processes capture samples.
The HTTP server supports CORS and byte ranges.
A timer repeats the last scaled image when ReplayKit supplies no new frames on a quiet screen.
This keeps segment output active during app navigation and quiet media screens.

App audio converts to a fixed output format when source rates or channel layouts change.
Invalid audio buffers reset the converter. Video capture continues, and missing audio becomes silence.
Native status tracks audio recoveries, repeated frames, segment duration, and the HLS target duration for local diagnostics.
These limits do not guarantee operation within the iOS extension memory limit. Device profiling remains necessary.

### Streaming and delay

Every new broadcast uses 0.25-second fragments and keyframe intervals. The app has no delay switches.
Quiet-screen updates and silent audio gaps use a 100-millisecond capture margin.
The sixteen-segment playlist contains about four seconds of media and requests a start 0.75 seconds before available media.
The `EXT-X-START` preference reduces the usual HLS safety margin. Receivers can ignore it.
Actual delay includes capture, encoding, network transfer, receiver buffering, and display.
The HLS target duration remains one second because HLS requires an integer.

The server publishes the playlist after it contains at least three target durations of media.
The extension publishes stream readiness immediately. A native monitor checks readiness every 250 milliseconds and starts TV playback.
This monitor also runs while the iOS approval sheet makes the app inactive.
When you stop screen sharing, the monitor stops automatic loading.
HLS receiver buffering still adds delay. These changes do not establish a measured end-to-end delay.
**Catch up to live** seeks to the receiver's live position without loading the stream again.

## Troubleshooting

### Broadcast stops or uses too much memory

Stop screen sharing before you enable **Low memory mode**.
Then start a new broadcast.
Actual memory use and playback stability require hardware tests.

### Broadcast pauses or Wi-Fi changes

A paused broadcast requires a fresh session after interruption.
An active stream does not migrate between Wi-Fi networks.

After an interruption or network change, start a new broadcast.

### TV shows borders or rejects playback

The landscape canvas stays fixed during source orientation changes.
Landscape content uses the TV width. Portrait content keeps its proportions with black borders on each side.
Older receivers can reject fragmented MP4 HLS. Hardware results will determine whether an MPEG-TS fallback is needed.

Relay has no integration with a specific media app.
Protected content can appear blank or produce no app audio.

## Technical References

- [Google: Cast overview and Default Media Receiver](https://developers.google.com/cast/docs/overview)
- [Google: iOS sender integration](https://developers.google.com/cast/docs/ios_sender/integrate)
- [Google: supported media](https://developers.google.com/cast/docs/media)
- [Apple: ReplayKit broadcast sample handler](https://developer.apple.com/documentation/replaykit/rpbroadcastsamplehandler)
- [Apple: capture restrictions](https://developer.apple.com/library/archive/qa/qa1970/)