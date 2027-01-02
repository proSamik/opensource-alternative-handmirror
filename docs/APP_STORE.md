# Mac App Store

`appstore.sh` makes the App Store package. It is the same app with the App Sandbox turned on (`AppStore.entitlements`).

## Once

1. Certificates: **Apple Distribution** and **Mac Installer Distribution** (Xcode, Settings, Accounts, Manage Certificates).
2. The API key from [RELEASING.md](RELEASING.md).
3. In [Identifiers](https://developer.apple.com/account/resources/identifiers/list), register `com.prosamik.eaglemirror` for macOS. In Profiles, create a **Mac App Store Connect** profile for it and save it as `~/.appstoreconnect/com.prosamik.eaglemirror.provisionprofile`. The profile expires with its certificate.
4. In [App Store Connect](https://appstoreconnect.apple.com/apps), choose +, New App: platform macOS, name Eagle Mirror, language English (U.S.), bundle ID `com.prosamik.eaglemirror`, SKU `eaglemirror`. Apple's API cannot do this step.

## Every version

1. Raise `CFBundleVersion` in `Info.plist`. Apple never takes the same number twice for a version.
2. `./appstore.sh --upload`
3. When the build has been processed, pick it on the version page, fill in the text below and submit for review.

## Listing

**Name:** Eagle Mirror

**Subtitle:** Camera check in the menu bar

**Category:** Photo & Video

**Keywords:** `webcam,selfie,video call,meeting,snap,photo,record,microphone,notch,preview,look,face`

**Promotional text:** Check how you look before every call, with one click in the menu bar.

**Description:**

> Check how you look before a call. Click the menu bar icon and your camera opens in a small mirror. Close it and the camera turns off.
>
> MIRROR
> • Opens from the menu bar, or with a click on the notch
> • Works with built-in, USB and virtual cameras, and with iPhone through Continuity Camera
> • Popover or window, in nine positions, on any display
> • Default, square or circle shape, with rotation
> • Digital zoom that can keep your face in the center
> • Choose 4K, 1080p and the other sizes your camera offers
>
> SNAPS AND VIDEO
> • Take a snap, with an optional photo frame and date
> • Save everything to one folder, or to Photos
> • Record video with the microphone you choose, or without sound
> • See your microphone level while you record
>
> RECORD SEVERAL CAMERAS
> • Record all your cameras together with one button, each in its own file
> • Quality, zoom and position for every camera
> • One microphone, and an optional video with all cameras in a grid
>
> SOUND CHECK
> • A live level shows whether your microphone is working
>
> PRIVATE
> • No account, no ads, no tracking
> • Pictures and recordings stay on your Mac
>
> Eagle Mirror is open source.

Do not name other apps in the listing. Apple rejects that.

**What's new in 1.2.0:**

> • Record several cameras at once, each in its own file
> • Choose the quality of each camera, such as 4K or 1080p
> • Zoom presets, exact zoom, and a picture that keeps your face in the center
> • Drag the window by its top edge
> • Recordings start reliably on a busy Mac

**Screenshots:** `docs/app-store/`, 2880 × 1800, in order.

**Support URL:** https://github.com/proSamik/opensource-alternative-handmirror/issues

**Privacy policy URL:** https://github.com/proSamik/opensource-alternative-handmirror/blob/main/PRIVACY.md

**App privacy:** Data Not Collected

**Encryption:** none (already answered in `Info.plist`)

**Notes for review:**

> Eagle Mirror is a menu bar app, so it has no Dock icon by default. The mirror opens by itself the first time. After that, click the webcam icon in the menu bar. Right-click it for the menu, Settings and Quit. No account is needed.
>
> Permissions: the camera is the main feature. The microphone is used for recordings and the optional level meter. Photos access only adds snaps and recordings, when the user chooses the Photo Library as the save location. Pictures folder access is used because snaps and recordings are saved there by default.

## License

The source is AGPL-3.0, whose terms conflict with the App Store's. The copyright holder may still publish it there. Before merging someone else's code, get their permission to include it in the App Store version.
