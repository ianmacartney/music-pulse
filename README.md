# Music Pulse

A native macOS menu bar switch that applies a 16 Hz volume pulse to audio playing through the current default output. Requires macOS 14.2 or later.

<img src="./screenshot.png" width="302" alt="Music Pulse enabled in the macOS menu bar with the 16 Hz pulse set to 25% strength.">

- Click the waveform to turn the pulse on or off. The filled circle means the effect is active.
- Right-click, Control-click, or Option-click for the strength slider and Quit. Reopening the running app also opens those controls.
- Strength starts at 12% and is saved between launches. It sets the amount that each pulse dips below the original level. Both ears receive the same pulse. The app starts off at each launch.

The first enable requests system audio recording permission. Allow Music Pulse and play a song. Until a signal arrives, the menu says “Waiting for music” and audio plays directly. If it stays there while music is playing, use **Audio Settings…** in the controls to check access. Processing happens in memory.

## Why 16 Hz?

In a sustained-attention experiment, 82 adults listened to versions of the same music with volume pulses at 8, 16, or 32 Hz, or with no added pulse. Listeners who reported more ADHD symptoms tended to perform better over time in the 16 Hz condition. A separate experiment comparing pulse depths found no statistically significant advantage for any depth. The lead author worked for Brain.fm, which produced the study music. [Woods et al., *Communications Biology* (2024), Experiment 4](https://doi.org/10.1038/s42003-024-07026-3)

That finding is why Music Pulse uses 16 Hz and leaves strength up to the listener. The researchers synchronized the pulses to two 120 BPM tracks. Music Pulse applies a fixed pulse to whatever is playing. Whether that helps with everyday work or improves clinical ADHD symptoms remains an open question.

There’s also a reason to try music you already like. In a separate study, people reported less mind-wandering during a simple attention task when listening to their preferred music than when working in silence. That study looked at music choice without testing an added pulse. [Kiss & Linnell, *Psychological Research* (2021)](https://doi.org/10.1007/s00426-020-01400-6)

## Build

With the Xcode command line tools and a macOS SDK that includes Core Audio process taps:

```sh
make
make test
open "build/Music Pulse.app"
```

The default build is locally signed. A signing identity can be supplied with `SIGN_IDENTITY` when building a fresh copy.

## Audio path

A device-scoped tap follows each output stream. The taps share a private aggregate device with the real output, which provides the playback clock. While waiting for permission or music, the callback writes silence and the direct path stays live. The filled waveform appears once the callback has written processed audio to the output. Once music arrives, the app excludes its own Core Audio process and switches to muted-when-tapped playback. Hardware inputs on duplex devices are disabled for the callback. Off and Quit release the audio graph.

The renderer applies one sinusoidal gain to all channels and smooths depth changes. The route follows default-output and sample-rate changes, and is released on sleep. The app leaves the system default output under the user's control.
