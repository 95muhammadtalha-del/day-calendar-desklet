# Day Calendar desklet (Cinnamon / Linux Mint)

Scrollable full-day (00:00–24:00) view of your Google Calendar on the desktop.
Refreshes every 1–5 minutes and **updates itself automatically** from this repo.

## Install (one time)

```bash
curl -fsSL https://raw.githubusercontent.com/95muhammadtalha-del/day-calendar-desklet/main/setup-day-calendar.sh | bash
```

Then:
1. Menu → **Online Accounts** → **Google** → login (keep **Calendar** ON).
2. Right-click desktop → **Add Desklets** → **Day Calendar** → **Add**.

## Use
- `‹ ›` previous / next day, `⟳` refresh now, click desklet = back to today.
- Right-click → **Configure**: refresh interval (1–5 min), size, hour height.
- Red line = current time; it auto-scrolls to now.

## Updates
The desklet checks `VERSION` in this repo every 3 hours. If it changed, it downloads
`setup-day-calendar.sh`, reinstalls (settings kept) and reloads itself.
Manual: `day-calendar-update`

### Publishing an update (developer)
Edit files in `gcal-day@desklet/`, then:
```bash
python build.py 1.2   # new version number
git commit -am "..." && git push
```

## Troubleshooting
- `python3 ~/.local/share/cinnamon/desklets/gcal-day@desklet/eds_events.py` should print JSON.
- No events? Open GNOME Calendar once so it syncs.
- Errors: `~/.xsession-errors` or Looking Glass (Alt+F2 → `lg`).
