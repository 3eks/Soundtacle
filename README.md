<p align="center">
  <img src="Assets/AppIcon.png" width="128" alt="Soundtacle icon">
</p>

<h1 align="center">Soundtacle</h1>

<p align="center">
  <b>Per-app volume control for your Mac.</b><br>
  A small volume mixer in the menu bar, with a fader for every app.
</p>

<p align="center">
  <a href="https://github.com/3eks/Soundtacle/releases/latest"><b>Download</b></a>
  &nbsp;·&nbsp; <a href="#install">Install</a>
  &nbsp;·&nbsp; <a href="#problems">Problems</a>
  &nbsp;·&nbsp; <a href="https://ko-fi.com/koroliner">Buy me a coffee</a>
</p>

<p align="center">
  <img src="Assets/Screenshots/mixer.webp" width="444" alt="Every app has a fader that moves with its sound. Music is turned up, Safari is muted.">
</p>

macOS has one volume for everything. Soundtacle gives each app its own, so a call
stays loud while the music gets quiet. The faders move with the sound: you can see
who is talking, and which app goes silent.

- Set the volume of each app from 0 to 400%
- Send an app to other speakers, or to several at once
- Shape the sound with a ten-band equalizer and presets
- Adjust the balance of each app
- Pick a look: Soundtacle, light, dark or system

It works without a driver, and apps you leave alone play as usual. Free and open
source.

## A closer look

Open an app to choose its outputs and draw its equalizer curve. The settings hold
the designs and the step size of the faders.

<p align="center">
  <img src="Assets/Screenshots/details.webp" width="400" alt="Music plays on three outputs, then its equalizer curve is changed">
  <img src="Assets/Screenshots/settings.webp" width="400" alt="The settings, switching between the light, the dark and the Soundtacle design">
</p>

**Good to know**

- Hold Option while dragging for fine control.
- Double-click the fader of an app to go back to 100%.
- Swipe sideways over a fader to change it step by step.
- Right-click an app to mute all others.
- Volumes only apply while Soundtacle is running. You can turn on Open at login
  in the settings.
- Music that is already loud distorts when you turn it up far above 100%.
- Apps you change play in stereo, even if they have surround sound.
- After a pause, the first moment of a sound can slip through at its original
  volume.

## Install

You need macOS 26 or later, because the panel is made of its glass. Apple silicon
and Intel both work.

1. **[Download Soundtacle](https://github.com/3eks/Soundtacle/releases/latest)**,
   open the `.dmg` file and drag the app to Applications.
2. Open it. macOS will say that it could not verify the app, because I don't pay
   for an Apple developer certificate. Click Done.
3. Go to System Settings → Privacy & Security, scroll down and click
   **Open Anyway**.
4. Click Continue in Soundtacle, then allow the audio access.

You have to repeat step 3 when you install a new version.

macOS calls the permission "System Audio Recording" because there is no other one
for changing the sound of apps. Soundtacle doesn't record anything, and it has no
access to the microphone. macOS may still show its recording indicator while the
panel is open or an app you changed is playing.

## Problems

**A fader does nothing.** Check that Soundtacle is turned on in System Settings →
Privacy & Security → Screen & System Audio Recording. After an update you may
have to remove it from that list and allow it again.

**The menu bar icon is missing.** The menu bar is probably full. Open Soundtacle
again from Applications to show the panel.

**macOS says the app is damaged.** Run
`xattr -dr com.apple.quarantine /Applications/Soundtacle.app` in Terminal.

**The sound is odd next to another sound mixer.** Only use one at a time.

If something else is wrong, please
[open an issue](https://github.com/3eks/Soundtacle/issues).

## Privacy

Sound stays on your Mac and is never saved. There is no tracking. The only
connection is the update check, which asks GitHub for the latest version. The
daily check is off by default.

Two things have no official way in macOS: reading the state of the audio
permission, and finding the app behind a helper process. For these, Soundtacle
calls functions of macOS that Apple doesn't document.

## Build it yourself

With Xcode 26 or later:

```bash
Scripts/build-app.sh
open dist/Soundtacle.app
```

## Support

Soundtacle is free. If you like it, you can
[buy me a coffee](https://ko-fi.com/koroliner) or leave a star.

## License

[GPL-3.0](LICENSE) or later. Please use a different name and icon if you publish
your own version.
