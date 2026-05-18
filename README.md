# Swipearr

Swipe right on movies to add them to your Radarr server. Swipe left to skip.

---

## What You Need

- A **Radarr** server — [radarr.video](https://radarr.video)
- A **qBittorrent** instance connected to Radarr as a download client
- A **TMDB API key** (free) — [themoviedb.org → Settings → API](https://www.themoviedb.org/settings/api)
- An Android phone (Android 5.0+)

---

## Download & Install

1. Go to the [Releases](../../releases) page and download `swipearr.apk` to your phone
2. Open the file and tap **Install**
   - If blocked, go to **Settings → Apps → Special app access → Install unknown apps** and allow it for your browser
3. Open the app

---

## Setup

On first launch, enter:

- **Radarr URL** — e.g. `http://192.168.1.10:7878`
- **Radarr API Key** — found in Radarr → Settings → General → Security
- **TMDB API Key** — found at themoviedb.org → Settings → API

Tap **Save & Start**.

---

## How It Works

- **Swipe right** to add a movie — Swipearr scans your indexers and sends the best torrent directly to qBittorrent via Radarr
- **Swipe left** to skip
- Use the **Search** tab to find any movie by name
- Switch between card **Swipe** view and poster **Grid** view using the button in the top-right corner

---

## ⭐ Manual Release Selection (Highly Recommended)

> Enable this in **Settings → Behaviour → Manual Release Selection**

By default, Swipearr picks the best torrent automatically. With **Manual Release Selection** turned on, swiping right opens a full interactive sheet showing every available release for that movie — including the exact file name, file size, seeder count, and which indexer it came from. You tap the one you want and it goes straight to qBittorrent.

This is especially useful if you care about:
- Picking a specific **resolution or encode** (e.g. 4K Remux vs. 1080p x265)
- Avoiding **dead torrents** by checking seeder counts yourself
- Choosing a release from a **preferred indexer**

It's off by default to keep things simple, but if you know your way around torrents it is the best way to use the app.

---

## Troubleshooting

**Nothing loads** — Check your TMDB API key in Settings → Connection

**Movies don't appear in Radarr** — Make sure your phone can reach the Radarr URL and the API key is correct

**No releases found** — Make sure you have indexers configured in Radarr and qBittorrent is connected as a download client
