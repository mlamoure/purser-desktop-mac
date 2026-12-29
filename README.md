# Purser for Mac

A native Mac app for [Purser](https://github.com/mlamoure/purser): your accounts and registers, bills,
budgets and investments, with your own AI agent one key away. It connects to your Purser server and
keeps in step with the web app and your other devices.

**This is a beta.** It does what the web app does, and it is new: check what matters to you against
the web app, and [report what is wrong](#report-a-problem).

[Download the disk image](https://github.com/mlamoure/purser-desktop-mac/releases)

## What you need

- A Mac with Apple silicon and macOS 26 or later.
- A Purser server of the same version as the app. Each release of the app names the server version it
  supports.
- **An HTTPS address for that server that both your Mac and its browser trust.** You sign in through
  the browser. The app can verify Purser's built-in certificate by its fingerprint, but that does not
  carry over to the browser. If you use the built-in certificate, set up
  [your own HTTPS reverse proxy](https://mlamoure.github.io/purser/how-to/reverse-proxy/) or
  [Tailscale](https://mlamoure.github.io/purser/how-to/tailscale/#connect-the-purser-apps) first.

**Before you download**, open your server's HTTPS address in the browser on your Mac. If it shows a
certificate warning, set up a trusted address first, and never go past the warning. You can keep using
the web app while you do.

## Install

1. Download `Purser-<version>.dmg` from the
   [releases](https://github.com/mlamoure/purser-desktop-mac/releases) and open it.
2. Drag Purser to the Applications folder, then eject the disk image.
3. Open Purser from Applications. The first time, macOS asks whether to open an app from the internet;
   it also says that Apple checked it. Click **Open**.

## Connect to your server

1. In Purser on the web, open **Settings → Agents & API → Signed-in devices** and copy the link under
   **Connect a device**.
2. Paste it into the Connect window and check that the server address is yours.
3. If Purser shows a fingerprint, compare it with the one that `purser admin connect-link` prints on the
   server. **Stop if they differ**: verify the server and copy a fresh link. Click **Trust This Server**
   only when they are the same.
4. Sign in through your browser, then return to the app. **Stop if the browser shows a certificate
   warning**, and never go past one: set up a trusted address first, as above. Never add Purser's
   certificate to your Mac's or browser's trusted certificates. The sign-in is kept in your Keychain.

If the server is on your own network, macOS asks whether Purser may find devices there. Purser needs
that to reach the server.

## Update

The beta does not look for updates. Watch the
[releases](https://github.com/mlamoure/purser-desktop-mac/releases), and update your server first.

1. Quit Purser.
2. Open the new disk image and drag Purser to the Applications folder. Choose **Replace**.
3. Open Purser. You are still signed in, and your windows come back.

## Report a problem

[Report it here](https://github.com/mlamoure/purser-desktop-mac/issues), with what you did, what you
expected and what happened instead. **Help → Copy Logs** in the app puts its logs on the clipboard for
your report; they name the versions of the app, the server and macOS. Anyone can read a report, so leave
out names, amounts, connection links and your server's address.

## Privacy

Purser for Mac talks only to your own Purser server. It has no AI of its own and sends nothing anywhere
else: no telemetry, no crash reports.

## Build it yourself

On a Mac, `scripts/bootstrap` names what is missing, `scripts/build` makes the app and `scripts/check`
runs its tests. The part without an interface is the Swift package in `PurserKit/`, which has a README
and a `scripts/check` of its own.

`scripts/release/build --unsigned` makes a disk image for yourself. With your own Developer ID
certificate, `scripts/release/build` signs it and `scripts/release/notarize` has Apple check it; each
says at its top what it reads.

## Licence

[PolyForm Noncommercial 1.0.0](LICENSE), as the Purser server.
