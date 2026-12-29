<img src="docs/icon.png" width="128" alt="Eagle Mirror icon">

# Eagle Mirror

Check your camera from the macOS menu bar, take a snap, or record a video. An open source alternative to Hand Mirror, written in Swift with no dependencies.

## Features

- **Mirror:** one click in the menu bar, or a click on the notch. The camera is on only while the mirror is open
- **Cameras and microphones:** built-in, USB, virtual and iPhone (Continuity Camera)
- **Popover or window:** nine positions, any display, manual position, locked aspect ratio, keep in front, close when unfocused, and a button that fills the screen
- **Mask:** default, square or circle, with 1× to 3× zoom and rotation
- **Snaps:** optional photo frame and handwritten date, saved to a folder or your Photo Library, or ask each time
- **Recording:** `.mov` with the microphone you choose, or no sound
- **Mic check:** live level, always or only on hover
- **Reactions:** buttons for the macOS hearts, balloons, confetti and more, on cameras that support them
- **Icons:** ten menu bar icons, four Dock icons, or hide the menu bar icon and use only the notch

## Build

Needs macOS 14.4 or later and the Xcode command line tools.

```sh
./build.sh
open "build/Eagle Mirror.app"
```

If you hide the menu bar icon, open the app again from Finder or Spotlight to get to Settings.

## Good to know

- Recordings keep the full camera picture. Rotation applies to them, but zoom and mask do not. Snaps include all three.
- The preview is flipped like a mirror. Saved files are not, unless you turn that on in Settings.
- Closing the mirror during a recording stops it and saves the file.

## Tests

```sh
./test.sh                        # checks how snaps are drawn
./test.sh "OBS Virtual Camera"   # also takes a snap and short recordings with that camera, then deletes them
```

## License

AGPL-3.0. Not affiliated with Hand Mirror.
