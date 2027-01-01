<p align="center">
  <img src="screenshots/icon.svg" width="80" alt="">
</p>

<h1 align="center">Purser for Mac</h1>

<p align="center">
  <strong>Your finances in a native Mac app, with your own AI agent a key away. In beta.</strong>
</p>

<p align="center">
  <a href="https://github.com/mlamoure/purser-desktop-mac/releases">Download the beta</a>
  ·
  <a href="#get-purser-for-mac">Install</a>
  ·
  <a href="https://mlamoure.github.io/purser/how-to/clients/">Apps guide</a>
  ·
  <a href="https://discord.gg/4YnFWRaSvq">Discord</a>
  ·
  <a href="https://github.com/mlamoure/purser-desktop-mac/issues">Report a problem</a>
</p>

<p align="center">
  <a href="https://github.com/mlamoure/purser-desktop-mac/releases"><img src="https://img.shields.io/github/v/release/mlamoure/purser-desktop-mac?include_prereleases&label=beta" alt="Latest beta"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/licence-free%20for%20personal%20use-blue" alt="Licence: free for personal use, PolyForm Noncommercial 1.0.0"></a>
  <a href="#get-purser-for-mac"><img src="https://img.shields.io/badge/Mac-Apple%20silicon%20%7C%20macOS%2026%2B-blue" alt="For Macs with Apple silicon and macOS 26 or later"></a>
  <a href="#get-purser-for-mac"><img src="https://img.shields.io/badge/signed%20and%20notarized-by%20Apple-blue" alt="Signed, and checked by Apple"></a>
</p>

<p align="center">
  <img src="screenshots/register-agent-light.png" width="900" alt="Purser for Mac showing a checking account. A chart of its balance over three months continues as a dashed 30-day forecast, above the register of transactions with their categories and running balance. In a pane at the right, the person asks what a charge is, and their agent answers that it is a monthly subscription and offers to track it as a bill.">
</p>

<p align="center">
  <em>An account's register and forecast, with your agent in a pane beside it. Demo data.</em>
</p>

Purser for Mac is the Mac app for [Purser](https://github.com/mlamoure/purser),
the self-hosted replacement for Quicken that works with your own AI agent:
accounts and registers, bills, budgets, forecasts and investments. It connects
to your own Purser server, so a change you make here shows in the web app and
on your other devices.

**This is a beta.** It does what the web app does, and it is new: check what
matters to you against the web app, and
[tell us what is wrong](https://github.com/mlamoure/purser-desktop-mac/issues).
Each release's notes list what is not in the beta yet.

## Made for the Mac

- **Windows and tabs.** Open accounts side by side, in windows or tabs. They
  come back where you left them.
- **Every command in the menu bar,** each with its key. **Help → Keyboard
  Shortcuts** lists them, `⌘K` goes to any page or account, and `⌥⌘F` searches
  every account.
- **Light and dark.** The app follows your Mac's appearance, and you can
  customize its toolbar.
- **Print, PDF and the Finder.** Print a register or a report, save it as a
  PDF, or drag selected rows to the Finder to get them as a file.
- **Your agent beside your work.** Select transactions and ask about them, or
  have your agent change something, in a pane at the right. The agent is
  optional, and the app has no AI of its own.
- **Signed, and checked by Apple.** Your sign-in is kept in your Mac's
  Keychain.

<p align="center">
  <img src="screenshots/overview-dark.png" width="900" alt="Purser for Mac in dark appearance. Overview shows net worth over the past year as a chart, this month's spending by category against the budget, late bills with a Mark Paid button, and the payments and deposits coming up.">
</p>

<p align="center">
  <em>Overview in dark appearance. Demo data.</em>
</p>

## What you can do

- **Work in the register.** Select a transaction, press Return and edit it in
  its row. Click the triangle beside a split to see its lines.
- **Clear what needs attention.** Confirm matches, transfers and categories,
  and handle late bills from one list.
- **Follow bills and budgets.** Schedule what repeats, see the forecast on an
  account's chart, and edit a budget amount in its cell.
- **Reconcile an account** to its online balance or a statement by ticking what
  the figure includes.
- **See your investments.** Holdings, lots, performance, allocation and tax.
  Set a target mix, estimate a sale before you make it, and record buys and
  splits in positions you keep by hand.
- **Follow loans and property.** Try an extra payment on a loan, or follow the
  equity in a home.
- **Import your history** from a CSV, QIF or Quicken for Mac file.
- **Manage your server** from the **Settings** window: bank connections,
  categories, rules, users, devices and API tokens.

<p align="center">
  <img src="screenshots/investments-light.png" width="900" alt="Purser for Mac's Investments page. A chart compares the value of four accounts over a year with what was put in, above a table of holdings grouped by account with shares, price, value, total gain and weight.">
</p>

<p align="center">
  <em>Investments: holdings by account, with the gain over the past year. Demo data.</em>
</p>

## Get Purser for Mac

You'll need:

- A Mac with Apple silicon and macOS 26 or later.
- A Purser server of the same version as the app. Each release says which
  server version it needs.
- **An HTTPS address for that server that both your Mac and its browser
  trust.** You sign in through the browser. The app can verify Purser's
  built-in certificate by its fingerprint, but that does not carry over to the
  browser. If you use the built-in certificate, set up
  [your own HTTPS reverse proxy](https://mlamoure.github.io/purser/how-to/reverse-proxy/)
  or [Tailscale](https://mlamoure.github.io/purser/how-to/tailscale/#connect-the-purser-apps)
  first.

**Before you download**, open your server's HTTPS address in the browser on
your Mac. If it shows a certificate warning, set up a trusted address first,
and never go past the warning. You can keep using the web app while you do.

1. Download `Purser-<version>.dmg` from the
   [releases](https://github.com/mlamoure/purser-desktop-mac/releases) and open
   it.
2. Drag Purser to the Applications folder, then eject the disk image.
3. Open Purser from Applications. The first time, macOS asks whether to open an
   app from the internet; it also says that Apple checked it. Click **Open**.

The beta does not look for updates. Watch the
[releases](https://github.com/mlamoure/purser-desktop-mac/releases) or the
[Purser Discord](https://discord.gg/4YnFWRaSvq), and update your server first.
Then quit Purser, drag the new version to the Applications folder and choose
**Replace**. You are still signed in, and your windows come back.

## Connect to your server

1. In Purser on the web, open **Settings → Agents & API → Signed-in devices**
   and copy the link under **Connect a device**.
2. Paste it into the Connect window and check that the server address is yours.
3. If Purser shows a fingerprint, compare it with the one that
   `purser admin connect-link` prints on the server. **Stop if they differ**:
   verify the server and copy a fresh link. Click **Trust This Server** only
   when they are the same.
4. Sign in through your browser, then return to the app. **Stop if the browser
   shows a certificate warning**, and never go past one: set up a trusted
   address first, as above. Never add Purser's certificate to your Mac's or
   browser's trusted certificates.

On a new server, the app takes you through the setup, from the administrator's
account to your bank and your agent.

If the server is on your own network, macOS asks whether Purser may find
devices there. Purser needs that to reach the server.

## Your records stay yours

Purser for Mac talks only to your own Purser server. It has no AI of its own
and sends nothing anywhere else: no telemetry, no crash reports.

## Contributing

Pull requests, bug reports and ideas are all welcome.

Purser for Mac is developed in a private repository and published here one
release at a time, so a pull request isn't merged with GitHub's button. It is
reviewed, applied there, and closed here when the release that carries it is
out. The release notes credit you.

By opening a pull request you agree that:

- the contribution is your own work, or you have the right to submit it;
- you keep its copyright, and it is licensed under this app's licence, the
  [PolyForm Noncommercial License 1.0.0](LICENSE);
- Mike Lamoureux may also license it on other terms as part of Purser, for
  example to give someone permission for commercial use.

## Help and licence

The [apps guide](https://mlamoure.github.io/purser/how-to/clients/) has more on
installing and connecting. For questions and help, join the
[Purser Discord](https://discord.gg/4YnFWRaSvq), where new releases are
announced too.

[Report a problem](https://github.com/mlamoure/purser-desktop-mac/issues) with
what you did, what you expected and what happened instead. **Help → Copy Logs**
puts the app's logs on the clipboard for your report; they name the versions
of the app, the server and macOS. Anyone can read a report, so leave out names,
amounts, connection links and your server's address.

### Build it yourself

On a Mac, `scripts/bootstrap` names what is missing, `scripts/build` makes the
app and `scripts/check` runs its tests. The part without an interface is the
Swift package in `PurserKit/`, which has a README and a `scripts/check` of its
own.

`scripts/release/build --unsigned` makes a disk image for yourself. With your
own Developer ID certificate, `scripts/release/build` signs it and
`scripts/release/notarize` has Apple check it; each says at its top what it
reads.

[PolyForm Noncommercial 1.0.0](LICENSE), as the Purser server: free for
personal use.
