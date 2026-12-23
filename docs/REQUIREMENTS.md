# Requirements

One app for one user that links their Android phone to their Mac on the same Wi-Fi, and fixes what other tools get wrong: looks, setup, dropped connections and features scattered across apps.

## Features

| Code | Feature | What it must do |
| --- | --- | --- |
| F1 | Pairing | Scan a QR once; reconnect by itself after sleep or a network change |
| F2 | Files | Drag and drop from the Mac, Share from the phone, with progress |
| F3 | Clipboard | Mac to phone automatically, phone to Mac with one tap |
| F4 | Notifications | Show on the Mac with app icon; dismiss and reply; choose which apps |
| F5 | Screen | See and control the phone inside a Wasla window |
| F6 | File browsing | Browse, download and upload shared storage; a switch on the phone turns it off; nothing is overwritten by an upload |
| F7, F8 | Phone status, find | Battery with a 15% alert; ring even when silent |
| F9, F10 | Links, media | Send pages both ways; control playback and volume |
| F11, F12 | Photos | Gallery newest first; optional automatic transfer to `Downloads/Wasla Photos` |
| F13, F14 | Scanner, remote | Paper to PDF on the Mac; phone controls Mac volume and slides |
| F15 | Incoming calls | See the caller on the Mac, reject or silence |
| F16 | SMS | Read and send; nothing is sent without pressing Send |
| F17 | App windows | Open one Android app in its own window with its real icon; the phone screen stays as it is |
| F18 | Finder | Phone storage as a volume, served locally |
| F19 | Camera and mic | Each has its own switch; both can appear to other Mac apps as "Wasla" |
| F24 | Verification codes | A code received by SMS is copied on the Mac, marked secret, never logged; can be turned off |
| F33, F34 | Calls, contacts | Call history and contact search; dial from the Mac, talk on the phone |
| F35, F36 | Scheduled messages, quick replies | The phone sends; never twice; ask first if more than 10 minutes late |
| F37, F38 | Resume, history | Broken transfers continue, even after the Mac app restarts |
| F39, F40 | Photo sizes, editing | Send original or JPEG; edit a phone file on the Mac, keeping both copies on conflict |
| F52 | Right-click send | "Send to Phone with Wasla" on files (not folders) |

## Camera and microphone timer

Each runs for one minute, then a Mac notification offers more time (15 min, 30 min, 1 hour or a chosen time, at most 12 hours). With no answer in 30 seconds it turns off. Closing the camera window does not turn it off, and the menu bar shows that it is on.

## Qualities

- **N1 Looks:** a native menu bar app on the Mac and a native-feeling Android app.
- **N2 Stability:** reconnects by itself.
- **N3 Security:** all traffic encrypted; nothing connects without the QR.
- **N4 Privacy:** no external server, no account.
- **N5 Language:** both apps are in English.

## Look

The reference is `design/ui-v3/`. The Mac follows Apple's own apps: grouped sidebar, system toolbar, tables, forms and colors, with Settings in its own window. The phone uses Material 3 in a One UI layout. Each name or message takes its direction from its first letter.

## Targets and later work

A Samsung phone on a recent Android, and a Mac on macOS 15+. USB transfer and access from outside the home network are not planned yet.
