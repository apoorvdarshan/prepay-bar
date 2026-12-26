<img src="docs/icon.png" width="96" alt="Prepay Bar icon: a coin half full of green liquid">

# Prepay Bar

Your Gemini API credit in the Mac menu bar, with an alert before it runs out.

Google AI Studio shows your prepaid balance on one web page and nowhere else: there is no
API for it. Prepay Bar reads that number using the Google sign-in already in your browser,
so there is no key to paste and no extra login.

<p>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/popover-dark.png">
    <img src="docs/popover-light.png" width="320" alt="Menu bar popover with the balance, days left and a 30-day spend chart">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/alerts-dark.png">
    <img src="docs/alerts-light.png" width="380" alt="Alerts tab with two low-credit amounts in rupees">
  </picture>
</p>

<sub>Pictures use invented numbers.</sub>

## What it does

- **Balance in the menu bar.** Just the amount, red when you are low. A coin that drains as you spend is optional.
- **Low-credit notifications.** Set up to five amounts. Each fires once per dip and resets after a top-up.
- **Your own currency.** Amounts, alerts and defaults follow your billing account (₹, $, €, ¥…). Nothing is converted.
- **Days left**, from your average spend over the last seven finished days.
- **A small Dock app too**, with the balance on its icon if you want it. Turn the Dock icon off to keep only the menu bar.

## Install

Needs macOS 14 or later, Xcode's command line tools, and a Chromium browser signed in to
[AI Studio](https://aistudio.google.com/billing).

```sh
cd prepay-bar
scripts/build-app.sh --install
```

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
- There are no analytics and no server.

## Limits

- These are Google's internal endpoints, not a public API. If Google changes the page, the app says it cannot read the
  balance instead of showing a wrong one, and notifies you once.
- Alerts are only as fresh as the last check (every 5 minutes by default) and need your Mac awake.
- Postpaid billing accounts have no balance, so they show spend only.
- If the sign-in expires, open AI Studio in that browser once.

## Development

```sh
swift test                                   # parsing, currency, alerts, cookie scoping
swift run PrepayBar --render build/render    # draws every screen with sample data, no window
"/Applications/Prepay Bar.app/Contents/MacOS/PrepayBar" --check   # what it can read, without personal details
```

MIT licensed. Not affiliated with or endorsed by Google. Gemini and Google AI Studio are trademarks of Google LLC.
