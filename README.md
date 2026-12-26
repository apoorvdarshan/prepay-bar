<img src="docs/icon.png" width="96" alt="Prepay Bar icon: a bored white duck on yellow">

# Prepay Bar

Your Gemini API credit in the Mac menu bar, with an alert before it runs out.

Google AI Studio shows your prepaid balance on one web page and nowhere else: there is no
API for it. Prepay Bar reads that number using the Google sign-in already in your browser,
so there is no key to paste and no extra login.

<p>
  <img src="docs/menu.png" width="330" alt="Menu bar menu with the balance, days left and a 30-day spend chart">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/alerts-dark.png">
    <img src="docs/alerts-light.png" width="380" alt="Alerts tab with two low-credit amounts in rupees">
  </picture>
</p>

<sub>Pictures use invented numbers.</sub>

## What it does

- **Balance in the menu bar.** A duck and the amount, both red when you are low. Either one can be hidden.
- **Low-credit notifications.** Drag a slider or type an amount, and see how many days of warning it gives you. Up to five
  alerts; each fires once per dip and resets after a top-up.
- **Your own currency.** Amounts, alerts and slider steps follow your billing account (₹, $, €, ¥…). Or pick another of
  about 160 currencies in Settings, converted with daily rates and shown next to the real amount.
- **Days left**, from your average spend over the last seven finished days.
- **A small window too**, and an optional Dock icon that can carry the balance. Turn it on in Settings.

## Light on memory

About 15 MB while it sits in the menu bar; an empty menu bar app takes 14 MB on macOS 27. Checks run in a helper that
exits after a few seconds, and after you use the menu or window the app quietly
restarts itself to give that memory back.

## Install

```sh
brew install --cask apoorvdarshan/tap/prepay-bar
```

Or `npm install -g prepay-bar && prepay-bar install`, or [download the DMG](https://github.com/apoorvdarshan/prepay-bar/releases/latest/download/Prepay-Bar.dmg).
All three are the same app, signed and notarized by Apple. Needs macOS 14 or later (Apple silicon or Intel) and a
Chromium browser signed in to [AI Studio](https://aistudio.google.com/billing).

On first launch macOS asks for two things:

1. **Full Disk Access**, because browsers' cookie files are protected. The app has a button that opens the right page.
   Turn on Prepay Bar, then press Relaunch.
2. **Keychain access to “Chrome Safe Storage”**, the key that unlocks those cookies. Choose *Always Allow*.

Chrome is tested. Brave, Edge, Arc, Vivaldi and Chromium store cookies the same way and are supported, but have not
been tested yet. Safari and Firefox are not supported.

## Privacy

Your Google cookies are as powerful as your password, so this is worth knowing:

- They are read from disk for each check, kept in memory, and sent only to `aistudio.google.com`,
  `payments.google.com` and two `clients6.google.com` services the billing page itself uses.
- They are never written anywhere or logged, and redirects are refused so they cannot follow one elsewhere.
- The app only reads. It has no code that buys credits or changes billing.
- The last balance, spend history and account email are saved in the app's preferences on your Mac.
- If you pick a currency other than your account's, exchange rates are downloaded once a day from `open.er-api.com`. That
  request says nothing about you or your balance. With the automatic currency it is never made.
- There are no analytics and no server.

## Limits

- These are Google's internal endpoints, not a public API. If Google changes the page, the app says it cannot read the
  balance instead of showing a wrong one, and notifies you once.
- Alerts are only as fresh as the last check (every 5 minutes by default) and need your Mac awake.
- Tested on Apple silicon with macOS 27. The Intel build and older macOS versions are untested.
- Postpaid billing accounts have no balance, so they show spend only.
- If the sign-in expires, open AI Studio in that browser once.

## Development

```sh
scripts/build-app.sh --install               # build, sign and install; needs Xcode
swift test                                   # parsing, currency, rates, alerts, cookie scoping
swift run PrepayBar --render build/render    # draws every screen with sample data, no window
"/Applications/Prepay Bar.app/Contents/MacOS/PrepayBar" --check   # what it can read, without personal details
```

Releases: [scripts/RELEASE.md](scripts/RELEASE.md). Exchange rates: [Rates By Exchange Rate API](https://www.exchangerate-api.com).

MIT licensed. Not affiliated with or endorsed by Google. Gemini and Google AI Studio are trademarks of Google LLC.
