# Hardware playback test

The test requires ten minutes of screen sharing across multiple apps, with audible app audio on the TV.
Relay uses 0.25-second segments automatically. There are no delay switches, diagnostic displays, or test reports in the app.

## Record the environment

Save these values in a separate notes app:

- iPhone model and iOS version
- TV model and software version
- Wi-Fi band and router model
- Maximum permitted delay in seconds
- App build and test date
- Low memory mode setting (1080p when off, 720p when on)

## Establish playback

1. Connect both devices to the same Wi-Fi network.
2. Start a broadcast with the README procedure.
3. Make sure that the TV shows the Relay screen.
4. After Relay shows **ON AIR**, open another app.

The connection status does not prove that the TV produces audible sound.

## Test multiple apps for ten minutes

Use a separate timer for the test:

| Time | Activity | Observation |
| --- | --- | --- |
| 0:00–2:00 | Browse the Home Screen, Settings, and another quiet app | Continued picture updates and delay |
| 2:00–4:00 | Play video, then open a different video app | Motion, sound, stalls, and synchronization |
| 4:00–6:00 | Alternate music, silent screens, and video | Audio recovery after each transition |
| 6:00–8:00 | Switch apps every 5–10 seconds and rotate the phone | Stability, orientation, and memory use |
| 8:00–10:00 | Return to each media app | Continued picture and sound |

Record each stall, its duration, and the app in use.
If iOS ends the broadcast, save the extension crash report from Xcode.

## Measure delay

1. Open a stopwatch app while screen sharing stays active.
2. Film the iPhone and TV together with a separate camera.
3. Compare the stopwatch readings on both screens.
4. Repeat the measurement three times.
5. Repeat after several app switches.
6. Save the measured delays in your notes.
7. Return to Relay and tap **Catch up to live**.
8. Measure the delay again.

Segment duration is not a measure of the full screen-to-TV delay.

## Test session control

1. Stop sharing from Relay.
2. Make sure that the iOS recording indicator disappears and TV playback stops.
3. Start a new broadcast.
4. Stop it with the iOS recording indicator.
5. Return to Relay and make sure that it shows the stopped session.
6. Start another broadcast and disconnect Wi-Fi.
7. Record the error behavior.
8. Reconnect Wi-Fi and start a new broadcast.

## Acceptance conditions

The test passes only if all conditions apply:

- One broadcast stays active across multiple apps for ten continuous minutes
- The TV shows changing screen content throughout the session
- Available app audio stays audible and synchronized after app switches
- The measured delay stays within the limit recorded before the test
- No unexpected broadcast termination occurs
