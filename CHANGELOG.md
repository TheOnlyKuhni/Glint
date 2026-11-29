# Changelog

All notable changes to Glint are listed here. Versions follow [Semantic Versioning](https://semver.org).

## [Unreleased]

### Added

- Auto Redact: the Redact tool's Redact Sensitive Info button covers email addresses, phone numbers, postal
  addresses, card numbers, IBANs, API keys and tokens, passwords, IP addresses and Social Security numbers found in
  the screenshot, in the chosen redact mode, as one undo step. The triangle next to it picks what is looked for (links
  and faces are off by default) in a list that stays open while you pick, and the choice is remembered. Each
  redaction's strength fits its text: pixelate's blocks are about one letter big, and the blurs grow with the text.
  Until the next click on the canvas, changing the mode or strength changes all the redactions it just added.
  Everything runs on the Mac

- Auto Redact can also find dates (written out, numeric and with a time, such as "12 May 2024", "May 12, 2024 at
  10:30", "12.05.1990", "3/15/2025" or "2024-05-12"); off by default, turned on in its list
- ⌘-click objects in Annotate to select several: they move, change style and are deleted together; ⌘-click a
  selected one to take it out again

- Resize › Pixels › Enhance: enlarges a screenshot with an AI upscaler (Real-ESRGAN, bundled, runs on the Mac on every
  supported macOS), which adds detail instead of blurring
- Video editor › Enhance: smoother motion (60 or 120 fps, frames made between the recorded ones) and a sharper picture
  at twice the size. Enhance Video makes an enhanced copy once while the editor waits (blurred, with progress and
  Cancel); then the preview, the timeline and the export use it, and the export offers the 2× size

- Video export › Frame Rate: the recording's own rate, common lower ones (fewer frames, smaller file), higher ones up to
  120 fps made with Apple's frame interpolation (macOS 15.4 and later), or a custom number

### Changed

- Video editor sections in a new order: Audio, Camera, Background, Filters, Cursor, Keystrokes, Captions, Animation
- The timeline's Edited/Raw Frames button switches with one click; it and Every Frame light up on hover and bounce
  when clicked
- Shorter Resize description
- The video export's Audio setting is a checkbox, like the editors' other settings
- New Forest background in the same soft style as the other landscape backgrounds
- The first setting of the Redact, Crop, Resize and Add Image panels follows the panel's title directly, without a
  line in between

### Fixed

- Recordings made at 120 fps were exported at 60 fps (every second frame dropped), and exporting them at 120 fps
  rebuilt the dropped frames by interpolation (slow, and worse than the real ones). They now export with all their
  frames
- Resize › Enhance: switching between Smooth, Sharp and Enhance could leave an earlier enhancement running, and its
  progress bar jumped back and forth

- Restoring a capture from the Capture History whose card was still in Quick Access left the card where it was, so the
  newest place in the stack still showed another capture. The card now moves to the newest place

## [1.1]

### Added

- Text in captures: Glint reads the text of every screenshot in the Capture History in the background and keeps it
  with the capture. Capture History has a search field (top left, ⌘F, or just start typing) that finds captures by
  their text, name or app
- Select and copy text in a screenshot: with the Select tool, drag across text, double-click a word or triple-click a
  line, then ⌘C
- Glint Cloud search by text: a screenshot's text goes along with its upload, and the Glint Cloud Library's search
  finds uploads by their name or text (also uploads from your other devices)
- Filters in both editors: looks (Vivid, Warm, Cool, Fade, Dramatic, Mono, Noir, Sepia, Ocean) with a Strength, and
  Adjust with light (exposure, contrast, highlights, shadows), color (a color profile, saturation, vibrance, hue) and
  effects (sharpness, sepia, a tint color). A filter covers the capture or everything (background and annotations
  too); in the video editor each segment can have its own. Save your own filters as presets, shared by both editors
- 17 background images that ship with Glint (gradients of light, landscapes, Liquid Glass and viscous drips)
- The video editor's Background has everything the screenshot editor's has: inset, auto-balance, brightness, blur,
  alignment, wallpapers and presets, and looks the same
- Moving an object with ⇧ shows a guide along the axis it's locked to
- Glint Cloud (beta): the link button on a Quick Access card (also in Capture History and a pin's menu) uploads the
  capture and copies a share link. Uploads expire after 30 days, each Mac has a fixed amount of storage, and
  Settings › Cloud shows what's used and deletes all uploads. Shown once the build has a Glint Cloud address; the
  service itself is in `Cloud/`
- Glint Cloud everywhere: "Upload to Glint Cloud" as an after-capture action, an "Upload Last Capture" menu bar item
  and shortcut (`glint://upload-last-capture`), and Glint Cloud in every Share menu (Quick Access, pins, both
  editors, and a new Share button in the GIF trimmer)
- Settings › Cloud lists this Mac's uploads (views, expiry, copy, open, delete) and lets you choose what's copied:
  the share link, the direct file link or Markdown
- Glint Cloud accounts without email or passwords: Settings › Cloud › Add a Device shows a QR code that opens your
  library on a phone (or a code for another Mac); the web library lists your uploads, devices and passkeys; a
  recovery key gets the account back if every device is lost; "Glint Cloud Library" in the menu bar opens it signed in
- Who can see each upload: anyone with the link, only me, people with a password, or invited people (each invite
  link works in one browser and can be revoked). Set it with the lock button in Settings › Cloud, Who Can See… in
  Capture History (also by clicking an upload's cloud badge) or in the web library's menu; new uploads can start as
  "Only me" or with a password of your choice
- Glint Cloud collections: several uploads behind one link, with its own who-can-see (anyone, only me, password,
  invited people), a grid page with a view per file, link previews, and tools for its owner (rename, remove, delete).
  Make them in Capture History (⌘-click several, Add to Collection…) or in the web library (select, Add to
  Collection); Settings › Cloud lists them. In the library, collections come first as cards with their facts (files,
  size, last update, views) and access menu; a collection's page has a back button, renaming in place with the pencil
  and Delete at the bottom; devices and passkeys moved to the library's Settings (menu at the top right)
- Glint Cloud Library window (menu bar › Glint Cloud Library): all uploads and collections with thumbnails, search,
  selection (⌘- and ⇧-click), who can see, Add to Collection, removing, renaming and deleting, dragging captures out,
  storage and Open in Browser
- Share pages have a Report form; reports reach the owner as a push notification with Take Down buttons
- Capture History: drag a capture straight out into another app; ⌘-click marks several to drag (or restore with Return)
  at once
- The magnifier also shows while picking an area to record, for a scrolling capture and in All-In-One

### Changed

- Both editors look and work alike: the same rail, white headlines with a short description, a subheading over every
  setting, checkboxes, and Share, Export and Done in the head bar (the screenshot editor's Save as… is now Export; the
  video editor's Save is now Done)
- Tooltips appear right away
- Gradients and images show one row each, with Show more; Blur appears under Plain color for image backdrops
- Crop › Straighten keeps the image's size: the turned capture shrinks to fit and the corners get the crop's Fill
- Default shortcuts: ⇧⌘3, ⇧⌘4, ⇧⌘5 and ⌃⌥⌘H for the Capture History (Capture Area & Copy has none by default)
- Hover hints on Quick Access cards reach past the card's edges instead of being cut off
- The Add Image panel no longer shows a long hint at the bottom
- Editor sidebars (Annotate, Background, Add Image, Crop, Resize) are grouped into clearly separated sections, with
  drop-downs in the sidebar's own style; Crop and Resize show the resulting size next to their button
- Recordings and video exports are much smaller: bitrates fit screen content instead of camera video
- Click highlights are drawn into the recording only, so they no longer cover what you click on screen
- After a screenshot, the app you were in has the focus again (its windows react to the first click), while the Quick
  Access card stays usable
- Swiping away a Quick Access card that's open in an editor closes the editor too, asking first about unsaved changes

### Fixed

- Changing a background (fill, corners, shadow, brightness…) shows at once, not only after moving Padding
- Picking a backdrop while the background was None showed nothing until Padding was raised
- Capturing while an editor was open behind another app could capture the editor instead of the app in front
- Swiping away a Quick Access card whose recording is open in the video editor: Save now lets the card go
- The full screen button next to the size fields (recording, All-In-One) reacts to hovering
- The magnifier's center marker is dark over light pixels, so it's visible on white

## [1.0]

The first stable release.

### Added

- About: a Support Glint button under the version, linking to Ko-fi
- After your 50th capture, a small note says thanks and links to Ko-fi. It shows once, closes with its ✕, and
  disappears by itself after half a minute

### Fixed

- Glint's windows (editors, Settings, Capture History) open in front instead of behind the app you were in
- Microphone, camera and keyboard permission prompts, and Glint's own alerts, show above the capture overlays

## [0.3] – Beta

Captions, a magnifier and hand-drawn shapes, plus many fixes from testing.

### Added

- Captions in the video editor: Generate Captions turns the speech into timed captions on your Mac, or add them by
  hand. Show them as phrases or word by word (social media style, with a pop or fade), pick a style (Classic,
  Outline, Social, Minimal) and adjust font, size, colors, box and position. Edit the transcript in the sidebar or
  move and retime captions on their timeline track. They're burned into exports (GIFs too), and Export can also save
  a subtitles file (.srt)
- Magnifier tool (Z) in the screenshot editor: an enlarged copy of an area, as a callout linked to it by a line or
  a cone, or as a lens in place. Circle or rounded rectangle, 1.5×–6× zoom (scroll over it to change it), pixel-sharp
  or smooth, with or without the annotations underneath
- Hand-drawn style for rectangles, ellipses, lines and arrows: sketched, slightly wobbly strokes with hatched fills,
  in three roughness levels. ⌘R draws the selected shape anew
- Quick Access: a bar above the top card tucks the stack away. It shows while the pointer is over the stack
- Quick Access: pull a card down (or swipe down with two fingers) to tuck the stack away, and pull the tab at the
  bottom up (or click it, or swipe up) to bring it back
- Quick Access: pull a card toward the screen edge, or swipe that way with two fingers, to close it like its ✕ button
- Quick Access: a card that's open in an editor shows "Being edited…" on hover, and a click on it brings its editor
  to the front
- Settings → Shortcuts warns while macOS's own screenshot shortcuts are still on and take Glint's keys, with a button
  to open the Keyboard settings
- [Setup instructions for AI agents](docs/agent-setup.md): point an agent at them to install and set up Glint
- The `glint` command line tool: `glint fullscreen`, `glint area`, `glint record`, `glint text` and every URL scheme
  command, waiting until Glint is done and printing the new file's path (or the text). Install it from Settings →
  Advanced → API, or with `glint install`
- [Automation docs](docs/command-line.md): every command for `glint` and `glint://` links, where captures end up, and
  settings keys for `defaults`
- Tabs for the screenshot and video editors: New Tab (⌘T, or + in the tab bar) opens a tab that lists your latest
  captures to pick from, or Choose File…. The shortcut can be changed in Settings → Shortcuts → Editors
- Settings → Annotate → "Open editors in tabs": Always, Never, or like System Settings
- Video editor, Studio Mode: icons left of the timeline name each track (camera, zooms, video, pointer, keyboard)
- Aspect ratios for social media: 4:5, 3:4, 2:3 and 1.91:1 in the Background tool, the video editor and Crop (and
  1.91:1 for recordings). The menus and tooltips say where each ratio is used
- The screenshot and video editors can go full screen
- Video editor: − and + beside the timeline zoom slider zoom in small steps

### Changed

- Quick Access sits behind the editor windows while Glint is in front, instead of covering them
- With "Open Annotate tool" and "Show Quick Access Overlay" both on after capture, the new screenshot shows in Quick
  Access right away (as being edited) instead of only after the editor closes
- Quick Access auto-close waits while any editor is open, and starts over for every card when something new arrives
- The tab shown while Quick Access is tucked away fades out after a second and comes back when the pointer is over
  its place
- Video editor: zooms, camera actions, clips and events lift out more clearly when the pointer is over them
- The tab shown while Quick Access is tucked away is now dark like the editors, and both it and the hide bar react
  to hover and clicks
- Capture History: Return keeps the history open after restoring, so you can bring back several in a row. A click
  still restores and closes
- New defaults: screenshots are also copied to the clipboard, the Capture History keeps captures for a week instead
  of 3 days, the recorder remembers the last area, and auto-close (when turned on) closes cards instead of saving
  them. Settings you changed yourself stay as they are
- README: step-by-step instructions for turning off Apple's screenshot shortcuts
- Opening Glint from Spotlight or Finder opens its menu bar menu instead of Settings, also when it wasn't running
- Screenshots include Glint's editors, Settings and History like any other window (only overlays and Quick Access
  stay out), and starting a screenshot no longer brings an open editor to the front
- Video editor: the rail buttons react to the pointer like the screenshot editor's; the timeline's track icons use
  the editor's own icons and Keystrokes uses a keyboard icon

### Fixed

- Spotlight no longer darkens the background around the screenshot (in the rounded corners, and around window
  captures with transparent edges)
- Capture History: Return on a capture did nothing; it now restores it
- The File menu showed AutoFill, Start Dictation and Emoji & Symbols; they're back in the Edit menu
- Recordings at 24 fps came out at about 21 fps on 60 Hz displays. Frames are now placed on an exact grid of the
  chosen frame rate, so 24, 30 and 60 fps recordings have exactly that rate, and the video editor exports them at it
  (it sometimes took a 30 fps recording for 60 fps)
- "Optimize GIFs" made GIFs up to 2.7× bigger. It now only merges repeated frames, so it never makes a GIF bigger and
  saves frames where the screen doesn't change
- The video editor preview showed macOS's generated subtitles next to your captions while playing
- Studio Mode keystrokes showed text that was typed later, cut off mid-word. Typing now builds up key by key
- Clicking into a caption's text could crash Glint, and merging captions after a split kept only the first text
- Quick Access could jump in front of the editor when a setting changed (for example in the Background tool), and
  reacted to the pointer while another window covered it
- A card stayed "Being edited…" after pinning from the editor
- A 2:3 background ratio zoomed the screenshot editor in instead of fitting the image

### Removed

- The Trash: the Capture History already keeps what you close in Quick Access until "Keep history" runs out.
  Deleting from the history now deletes for good (Glint asks first)

## [0.2] – Beta

The first public release.

### Added

- Trash: captures removed from the Capture History can be put back. Open it from the history's "…" menu or Settings →
  Advanced, and empty it by hand or automatically after 1 to 90 days
- Open images in Annotate from Finder: Open With, the "Open in Glint Annotate" service, or by dropping them on the Dock
  icon, including images not made with Glint
- Video editor: ←/→ and the ‹ › buttons move through the video: a tap nudges, holding speeds up. ⌥←/→ step one frame,
  ⌘←/→ go to the start or end, K pauses
- Video editor: background presets, shared with the screenshot editor
- Video editor: export as MP4, MOV or GIF
- Crop & Resize: a zoom lens shows the exact pixels while a handle is dragged
- TIFF as a screenshot format, and a Format choice in the Save panels for screenshots
- Hover animations on the video editor's buttons and on the timeline's zooms, camera actions, clips and events

### Changed

- Release builds run natively on Intel as well as Apple silicon
- Screenshot editor: a new toolbar (a dark dock with the tools in groups and a sliding selection); the head bars'
  buttons and Drag Me now match the bottom bar's buttons
- Stepping one frame in the video editor is now ⌥←/→

### Fixed

- Recordings ending on a still screen had a video track shorter than their sound, and such recordings couldn't be
  exported from the video editor
- Alerts opened from the Capture History sat below it and couldn't be clicked
- Rotated photos (EXIF orientation) opened sideways in Annotate; grayscale, indexed and 16-bit images are converted on
  opening, and a file's DPI only counts as a screen scale at 144 or 216

- Glint crashed when "Show menu bar icon" was switched in Settings. With the icon hidden, it now still appears during
  a recording, so a recording can always be stopped
- "Convert to sRGB profile" converts the colors instead of only relabeling them
- The recording control bar no longer appears in full-screen recordings
- 30 fps GIFs played about 10% too fast
- Window captures opened in the editor at the wrong size with "Scale Retina screenshots to 1x"
- A capture could be lost when its name contained "/", and an empty or dot-first file name format produced broken or
  hidden files
- With both "Open Annotate tool" and Quick Access on, closing the editor showed the capture twice
- Closing an Annotate window removed the Dock icon while a video editor was still open
- "Keep history" is applied while Glint keeps running, not only at launch
- "Save as…" can't give a file an extension that doesn't match its format

### Changed

- "Always on top" applies to open Annotate windows right away
- Removed the "Show color names" setting, which did nothing: the editor always shows color names
- The log file starts over at 2 MB

## [0.1] – Beta

First beta release.

- Screenshots: area, window, full screen, previous area, self-timer, All-In-One, scrolling capture, Capture Text (OCR)
- Annotate editor with shapes, arrows, text, counters, pen, highlighter, blur and pixelate, spotlight, backgrounds,
  Crop & Resize
- Screen and window recording (video and GIF) with audio, camera, clicks and keystrokes; video editor
- Quick Access overlay, Pin to the Screen, Capture History
- Automatic updates (Sparkle) and a built-in uninstaller
