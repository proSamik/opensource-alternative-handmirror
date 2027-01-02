<p align="center"><img src="docs/images/banner.jpg" alt="Eagle Mirror: a bald eagle with a camera lens for an eye next to the round mirror window. Check your camera from the menu bar."></p>

<p align="center">
  <a href="https://github.com/proSamik/opensource-alternative-handmirror/stargazers"><img src="https://img.shields.io/github/stars/proSamik/opensource-alternative-handmirror?style=social&label=Star%20this%20repo" alt="Star this repo on GitHub"></a>
  &nbsp;
  <img src="https://visitor-badge.laobi.icu/badge?page_id=proSamik.opensource-alternative-handmirror&left_text=Page%20views" alt="Page views">
  &nbsp;
  <a href="https://github.com/sponsors/prosamik"><img src="https://img.shields.io/badge/Sponsor-%E2%9D%A4-db61a2?logo=githubsponsors&logoColor=white" alt="Sponsor on GitHub"></a>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/platform-macOS%2014.4%2B-000000" alt="Platform: macOS 14.4 or later">
  <img src="https://img.shields.io/badge/Swift-native-F05138?logo=swift&logoColor=white" alt="Native Swift">
  <img src="https://img.shields.io/badge/dependencies-0-2ea44f" alt="No dependencies">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-AGPL--3.0-blue" alt="License: AGPL-3.0"></a>
</p>

# Eagle Mirror

**An open source alternative to Hand Mirror.**

Check how you look before a call with one click in the menu bar or on the notch, then take a snap or record a video. It is a small native Swift app with no dependencies, no account and no network access of its own.

## Demo

<a href="https://www.youtube.com/watch?v=DpDVTec0nyQ"><img src="docs/images/demo.jpg" alt="Play the demo video"></a>

<p align="center"><sub>Click to play on YouTube (00:28)</sub></p>

## Screenshots

<table>
  <tr>
    <td colspan="2" align="center" valign="top"><img src="docs/images/multicam.png" width="840" alt="The Record Several Cameras window with four cameras at once: front, side, close-up and desk, each with its own quality and zoom"><br><sub>Several cameras at once: front, side, close-up and desk</sub></td>
  </tr>
  <tr>
    <td align="center" valign="top"><img src="docs/images/mirror.png" height="260" alt="The mirror window with close, full screen, settings, snap and record buttons"><br><sub>The mirror</sub></td>
    <td align="center" valign="top"><img src="docs/images/recording.png" height="260" alt="The mirror while recording, with a timer, the microphone level and a stop button"><br><sub>Recording</sub></td>
  </tr>
  <tr>
    <td align="center" valign="top"><img src="docs/images/circle.png" height="260" alt="The mirror with a round mask"><br><sub>Circle mask</sub></td>
    <td align="center" valign="top"><img src="docs/images/settings-snaps.png" height="260" alt="Snaps settings: photo frame, date and save automatically"><br><sub>Settings: Snaps</sub></td>
  </tr>
  <tr>
    <td align="center" valign="top"><img src="docs/images/settings-window.png" height="260" alt="Window settings: popover or window, nine positions, display and window behaviour"><br><sub>Settings: Window</sub></td>
    <td align="center" valign="top"><img src="docs/images/settings-icons.png" height="260" alt="Icon settings: ten menu bar icons and two app icons"><br><sub>Settings: Icons</sub></td>
  </tr>
</table>

<sub>Real app windows. AI-generated pictures stand in for the cameras.</sub>

## Features

- **Mirror:** one click in the menu bar, or a click on the notch. It stays open until you click again. The camera is on only while the mirror is open
- **Cameras and microphones:** built-in, USB, virtual and iPhone (Continuity Camera)
- **Popover or window:** nine positions, any display, or drag it by the top edge to where you want it, always in the shape of the camera picture, keep in front, and a button that fills the screen
- **Quality:** pick 4K, 1080p and the other sizes and frame rates a camera offers, in the menu or Settings
- **Digital zoom:** 1× to 5× with presets, an exact number, or a pinch on the trackpad. Drag the picture to move it, or let it keep your face in the center
- **Mask:** default, square or circle, with rotation
- **Snaps:** optional photo frame and handwritten date
- **Quick recorder:** `.mov` with the microphone you choose, or no sound. A live level next to the timer shows that you can be heard
- **Record several cameras at once:** every camera in its own original file, one microphone, and an optional grid video. Each camera has its own quality setting. See [below](#record-several-cameras)
- **One place for everything:** snaps and recordings go to `Pictures/Eagle Mirror`, another folder you choose, or your Photo Library
- **Mic check:** live level, always or only on hover
- **Reactions:** buttons for the macOS hearts, balloons, confetti and more, on cameras that support them
- **Icons:** ten menu bar icons, two Dock icons, move the icon to either end of the menu bar, or hide it and use only the notch

## Record several cameras

Choose **Record Several Cameras…** in the menu, or **Settings, Window, Advanced**. Built-in, USB, iPhone and virtual cameras (such as OBS) all show up, and one button records them together. You get a folder with:

- one `.mov` per camera in its full size, such as `LG Smart Cam.mov`
- `Microphone.wav`, uncompressed
- `Grid.mov` with all cameras in one picture and sound, if you turn it on

Each camera has its own quality, zoom and position. Click a camera to see it large in its full size and judge the picture, and use the button next to it for full screen. The zoom is used for the preview and the grid. The camera files keep the full original picture unless you turn on **Zoom in the camera files too**.

All files start and end at the same moment, so they line up in a video editor without syncing. USB cameras can still show things a few frames late, so clap once at the start if you need an exact match.

Pictures go from the camera to the Mac's hardware video encoder (HEVC) without being copied, and Metal draws the preview and the grid. Two 1080p cameras with the grid use about 30% of one CPU core on a MacBook Air M2.

An iPhone has to be locked and still to send its picture. The window tells you when a camera stops sending.

## Install

**[Download the latest version](https://github.com/proSamik/opensource-alternative-handmirror/releases/latest)**, open the `.dmg` and drag Eagle Mirror to Applications. It runs on Apple silicon and Intel, and is signed and notarized by Apple.

Or build it from source. You need macOS 14.4 or later and the Xcode command line tools (`xcode-select --install`):

```sh
git clone https://github.com/proSamik/opensource-alternative-handmirror.git
cd opensource-alternative-handmirror
./build.sh
open "build/Eagle Mirror.app"
```

macOS asks for the camera the first time you open the mirror.

## Performance

Measured on a MacBook Air M2 with 24 GB of memory: about 15 MB of memory with the mirror closed, 90 to 150 MB with it open, and an app size of 2.4 MB.

## Good to know

- If you hide the menu bar icon, open the app again from Finder or Spotlight to get to Settings.
- Recordings keep the full camera picture. Rotation applies to them, but zoom and mask do not. Snaps include all three.
- The preview is flipped like a mirror. Saved files are not, unless you turn that on in Settings.
- Closing the mirror during a recording stops it and saves the file.

## Tests

```sh
./test.sh                        # checks how snaps are drawn
./test.sh "OBS Virtual Camera"   # also takes a snap and short recordings with that camera, then deletes them
```

`./test.sh --all 10` records 10 seconds with every connected camera and the microphone, checks that the files line up, then deletes them.

## More apps

- [Mirror Howl](https://github.com/proSamik/mirror-howl): mirror and control your iPhone, iPad or Android device from your Mac.
- [Panda Stream](https://github.com/proSamik/panda-stream): turn an iPad Pro into a live-streaming studio.
- [Raccoon Cleaner](https://github.com/proSamik/opensource-alternative-memorycleaner): free up memory and storage from the menu bar.

## For maintainers

[Make a release](docs/RELEASING.md) · [Publish to the Mac App Store](docs/APP_STORE.md) · [Privacy policy](PRIVACY.md)

## License

[AGPL-3.0](LICENSE). Not affiliated with Hand Mirror.
