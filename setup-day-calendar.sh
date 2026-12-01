#!/usr/bin/env bash
# One-file installer / updater: Day Calendar desklet for Cinnamon (Linux Mint).
#   First install:   bash setup-day-calendar.sh
#   or one line:     curl -fsSL https://raw.githubusercontent.com/95muhammadtalha-del/day-calendar-desklet/main/setup-day-calendar.sh | bash
#   Auto-update:     the desklet checks GitHub every 3 hours and updates itself.
#   Update (local):  bash setup-day-calendar.sh --update      (run the NEW version of this file)
#   Update (online): day-calendar-update                      (needs UPDATE_URL below)
set -e
VERSION="1.1"
# Optional: put a direct link to the latest version of this file here
# (e.g. a GitHub raw / Gist raw URL). Then `day-calendar-update` downloads and installs it.
UPDATE_URL="https://raw.githubusercontent.com/95muhammadtalha-del/day-calendar-desklet/main/setup-day-calendar.sh"

UUID="gcal-day@desklet"
D="$HOME/.local/share/cinnamon/desklets/$UUID"
MODE="install"
[ "$1" = "--update" ] && MODE="update"

if [ "$1" = "--online-update" ]; then
    [ -z "$UPDATE_URL" ] && { echo "UPDATE_URL is not set in this script."; exit 1; }
    TMP="$(mktemp)"
    UPDATE_URL="$UPDATE_URL?t=$(date +%s)"
    echo "Downloading latest version..."
    if command -v curl >/dev/null; then curl -fsSL "$UPDATE_URL" -o "$TMP"; else wget -qO "$TMP" "$UPDATE_URL"; fi
    bash -n "$TMP" || { echo "Downloaded file is broken, aborting."; exit 1; }
    exec bash "$TMP" --update
fi

if [ "$MODE" = "install" ]; then
    echo "Installing packages (sudo password may be asked)..."
    sudo apt install -y gnome-online-accounts evolution-data-server gir1.2-edataserver-1.2 gir1.2-ecal-2.0 gir1.2-ical-3.0 python3-gi curl
else
    OLD="$(cat "$D/VERSION" 2>/dev/null || echo unknown)"
    echo "Updating Day Calendar: $OLD -> $VERSION (your settings are kept)"
fi
rm -rf "$D" && mkdir -p "$D"

cat > "$D/metadata.json" <<'__EOF_metadata_json__'
{
    "uuid": "gcal-day@desklet",
    "name": "Day Calendar",
    "description": "Scrollable full-day view of your Google (and other) calendars via Online Accounts. Auto-refreshes every few minutes.",
    "max-instances": "3",
    "version": "1.0"
}
__EOF_metadata_json__

cat > "$D/settings-schema.json" <<'__EOF_settings_schema_json__'
{
    "refresh-interval": {
        "type": "spinbutton",
        "default": 2,
        "min": 1,
        "max": 5,
        "step": 1,
        "units": "minutes",
        "description": "Refresh every"
    },
    "width": {
        "type": "spinbutton",
        "default": 320,
        "min": 200,
        "max": 900,
        "step": 10,
        "units": "px",
        "description": "Width"
    },
    "height": {
        "type": "spinbutton",
        "default": 520,
        "min": 200,
        "max": 1400,
        "step": 10,
        "units": "px",
        "description": "Height"
    },
    "hour-height": {
        "type": "spinbutton",
        "default": 48,
        "min": 24,
        "max": 120,
        "step": 2,
        "units": "px",
        "description": "Height of one hour"
    }
}
__EOF_settings_schema_json__

cat > "$D/stylesheet.css" <<'__EOF_stylesheet_css__'
.gcal-main {
    background-color: rgba(24, 26, 32, 0.88);
    border-radius: 12px;
    padding: 10px;
    color: #e8e8ea;
}
.gcal-header { spacing: 6px; padding-bottom: 6px; }
.gcal-title { font-size: 1.1em; font-weight: bold; }
.gcal-btn {
    padding: 2px 8px;
    border-radius: 6px;
    background-color: rgba(255, 255, 255, 0.08);
}
.gcal-btn:hover { background-color: rgba(255, 255, 255, 0.2); }
.gcal-status { font-size: 0.8em; color: #9a9aa2; padding-top: 4px; }
.gcal-allday { spacing: 3px; padding-bottom: 6px; }
.gcal-allday-item {
    padding: 2px 6px;
    border-radius: 4px;
    font-size: 0.9em;
    color: #ffffff;
}
.gcal-hour-label { font-size: 0.75em; color: #8a8a92; }
.gcal-event {
    border-radius: 5px;
    padding: 2px 5px;
    color: #ffffff;
    font-size: 0.85em;
}
.gcal-event-time { font-size: 0.8em; color: rgba(255,255,255,0.85); }
__EOF_stylesheet_css__

cat > "$D/desklet.js" <<'__EOF_desklet_js__'
const Desklet = imports.ui.desklet;
const Settings = imports.ui.settings;
const St = imports.gi.St;
const Clutter = imports.gi.Clutter;
const GLib = imports.gi.GLib;
const Mainloop = imports.mainloop;
const Util = imports.misc.util;

const LABEL_W = 42;
const REPO_RAW = "https://raw.githubusercontent.com/95muhammadtalha-del/day-calendar-desklet/main";
const UPDATE_CHECK_SECS = 3 * 3600; // check for a new version every 3 hours

function pad(n) { return (n < 10 ? "0" : "") + n; }
function fmtTime(d) { return pad(d.getHours()) + ":" + pad(d.getMinutes()); }

class DayCalendarDesklet extends Desklet.Desklet {
    constructor(metadata, deskletId) {
        super(metadata, deskletId);
        this.metadata = metadata;
        this._events = [];
        this._busy = false;
        this._dayOffset = 0;
        this._refreshTimer = 0;
        this._nowTimer = 0;
        this._didAutoScroll = false;

        this.settings = new Settings.DeskletSettings(this, metadata.uuid, deskletId);
        this.settings.bind("refresh-interval", "refreshInterval", () => this._restartTimer());
        this.settings.bind("width", "width", () => this._buildUI());
        this.settings.bind("height", "height", () => this._buildUI());
        this.settings.bind("hour-height", "hourHeight", () => this._buildUI());

        this._buildUI();
        this._fetch(true);
        this._restartTimer();
        // Move the "now" line every minute
        this._nowTimer = Mainloop.timeout_add_seconds(60, () => { this._renderEvents(); return true; });

        // Auto-update: check shortly after start, then every few hours
        this._updateTimer = Mainloop.timeout_add_seconds(30, () => {
            this._checkForUpdate();
            this._updateTimer = Mainloop.timeout_add_seconds(UPDATE_CHECK_SECS, () => { this._checkForUpdate(); return true; });
            return false;
        });
    }

    _localVersion() {
        try {
            let [ok, bytes] = GLib.file_get_contents(this.metadata.path + "/VERSION");
            return ok ? imports.byteArray.toString(bytes).trim() : "";
        } catch (e) { return ""; }
    }

    _checkForUpdate() {
        let cmd = "curl -fsSL --max-time 20 " + GLib.shell_quote(REPO_RAW + "/VERSION?t=" + Date.now());
        Util.spawnCommandLineAsyncIO(cmd, (stdout, stderr, code) => {
            let remote = (stdout || "").toString().trim();
            if (code !== 0 || !/^[0-9][0-9.]*$/.test(remote)) return;
            if (remote === this._localVersion()) return;
            this.status.text = "Updating to v" + remote + "…";
            let script = this.metadata.path + "/setup-day-calendar.sh";
            Util.spawnCommandLineAsyncIO("bash " + GLib.shell_quote(script) + " --online-update", () => {});
        });
    }

    _buildUI() {
        this.main = new St.BoxLayout({ vertical: true, style_class: "gcal-main",
                                       width: this.width, height: this.height });

        // Header: < Title > ⟳
        let header = new St.BoxLayout({ style_class: "gcal-header" });
        let prev = new St.Button({ label: "‹", style_class: "gcal-btn" });
        let next = new St.Button({ label: "›", style_class: "gcal-btn" });
        let reload = new St.Button({ label: "⟳", style_class: "gcal-btn" });
        this.titleLabel = new St.Label({ style_class: "gcal-title", y_align: Clutter.ActorAlign.CENTER });
        prev.connect("clicked", () => this._changeDay(-1));
        next.connect("clicked", () => this._changeDay(1));
        reload.connect("clicked", () => this._fetch(true));
        this.titleLabel.reactive = true;
        header.add(prev);
        header.add(this.titleLabel, { expand: true, x_fill: false, x_align: St.Align.MIDDLE });
        header.add(next);
        header.add(reload);
        this.main.add(header);

        this.allDayBox = new St.BoxLayout({ vertical: true, style_class: "gcal-allday" });
        this.main.add(this.allDayBox);

        // Scrollable 24h timeline
        this.scroll = new St.ScrollView({ x_fill: true, y_fill: true });
        this.scroll.set_policy(St.PolicyType.NEVER, St.PolicyType.AUTOMATIC);
        this.timeline = new St.Widget({ layout_manager: new Clutter.FixedLayout(),
                                        height: 24 * this.hourHeight, reactive: true });
        let wrap = new St.BoxLayout({ vertical: true });
        wrap.add_actor(this.timeline);
        this.scroll.add_actor(wrap);
        this.main.add(this.scroll, { expand: true });

        this.status = new St.Label({ style_class: "gcal-status", text: "Loading…" });
        this.main.add(this.status);

        this.setContent(this.main);
        this._didAutoScroll = false;
        this._renderEvents();
    }

    _changeDay(delta) {
        this._dayOffset = delta === 0 ? 0 : this._dayOffset + delta;
        this._events = [];
        this._didAutoScroll = false;
        this._renderEvents();
        this._fetch(false);
    }

    _dayStart() {
        let d = new Date();
        d.setHours(0, 0, 0, 0);
        d.setDate(d.getDate() + this._dayOffset);
        return d;
    }

    _restartTimer() {
        if (this._refreshTimer) Mainloop.source_remove(this._refreshTimer);
        let secs = Math.max(1, Math.min(5, this.refreshInterval || 2)) * 60;
        // --refresh asks EDS to pull fresh data from Google each cycle
        this._refreshTimer = Mainloop.timeout_add_seconds(secs, () => { this._fetch(true); return true; });
    }

    _fetch(forceRefresh) {
        if (this._busy) return;
        this._busy = true;
        let d = this._dayStart();
        let iso = d.getFullYear() + "-" + pad(d.getMonth() + 1) + "-" + pad(d.getDate());
        let script = this.metadata.path + "/eds_events.py";
        let cmd = ["python3", script, iso];
        if (forceRefresh) cmd.push("--refresh");

        Util.spawnCommandLineAsyncIO(cmd.map(a => GLib.shell_quote(a)).join(" "), (stdout, stderr, code) => {
            this._busy = false;
            try {
                let data = JSON.parse(stdout);
                if (data.date === iso || !data.date) this._events = data.events || [];
                let t = new Date();
                this.status.text = data.error ? ("⚠ " + data.error)
                                              : ("Updated " + fmtTime(t) + " · " + this._events.length + " events");
            } catch (e) {
                this.status.text = "⚠ Could not read calendar: " + (stderr || e.message).toString().slice(0, 120);
            }
            this._renderEvents();
        });
    }

    _renderEvents() {
        if (!this.timeline) return;
        let dayStart = this._dayStart();
        let dayStartTs = dayStart.getTime() / 1000;
        let H = this.hourHeight;
        let width = this.width - 20 - 14; // padding + scrollbar
        let isToday = this._dayOffset === 0;

        this.titleLabel.text = isToday ? "Today · " + dayStart.toDateString().slice(0, 10)
                                       : dayStart.toDateString();

        this.timeline.destroy_all_children();
        this.allDayBox.destroy_all_children();

        // Hour grid
        for (let h = 0; h < 24; h++) {
            let line = new St.Widget({ style: "background-color: rgba(255,255,255,0.08);",
                                       width: width - LABEL_W, height: 1 });
            line.set_position(LABEL_W, h * H);
            this.timeline.add_actor(line);
            let lbl = new St.Label({ text: pad(h) + ":00", style_class: "gcal-hour-label" });
            lbl.set_position(2, h * H - (h ? 7 : 0));
            this.timeline.add_actor(lbl);
        }

        let timed = [];
        for (let ev of this._events) {
            if (ev.allDay) {
                let a = new St.Label({ text: ev.title, style_class: "gcal-allday-item",
                                       style: "background-color: " + ev.color + ";" });
                this.allDayBox.add(a);
            } else {
                timed.push({
                    ev: ev,
                    s: Math.max(0, (ev.start - dayStartTs) / 3600),
                    e: Math.min(24, (ev.end - dayStartTs) / 3600)
                });
            }
        }
        this.allDayBox.visible = this.allDayBox.get_n_children() > 0;

        // Overlap layout: group overlapping events, give each a column
        timed.sort((a, b) => a.s - b.s || b.e - a.e);
        let groups = [], cur = [], curEnd = -1;
        for (let t of timed) {
            if (t.s >= curEnd && cur.length) { groups.push(cur); cur = []; curEnd = -1; }
            cur.push(t); curEnd = Math.max(curEnd, t.e);
        }
        if (cur.length) groups.push(cur);

        let areaW = width - LABEL_W - 4;
        for (let g of groups) {
            let colEnds = [];
            for (let t of g) {
                let c = colEnds.findIndex(end => end <= t.s);
                if (c < 0) { c = colEnds.length; colEnds.push(0); }
                colEnds[c] = t.e;
                t.col = c;
            }
            let cols = colEnds.length;
            for (let t of g) {
                let w = Math.floor(areaW / cols) - 2;
                let h = Math.max(18, (t.e - t.s) * H - 2);
                let box = new St.BoxLayout({ vertical: true, style_class: "gcal-event",
                    style: "background-color: " + t.ev.color + ";", width: w, height: h, clip_to_allocation: true });
                let st = new Date(t.ev.start * 1000), en = new Date(t.ev.end * 1000);
                box.add(new St.Label({ text: t.ev.title }));
                if (h > 30) box.add(new St.Label({ text: fmtTime(st) + "–" + fmtTime(en) +
                    (t.ev.location ? " · " + t.ev.location : ""), style_class: "gcal-event-time" }));
                box.set_position(LABEL_W + 4 + t.col * (w + 2), t.s * H + 1);
                this.timeline.add_actor(box);
            }
        }

        // Current-time line
        if (isToday) {
            let now = new Date();
            let y = (now.getHours() + now.getMinutes() / 60) * H;
            let nl = new St.Widget({ style: "background-color: #ff4d4d;", width: width - LABEL_W, height: 2 });
            nl.set_position(LABEL_W, y);
            this.timeline.add_actor(nl);
            if (!this._didAutoScroll) {
                this._didAutoScroll = true;
                Mainloop.idle_add(() => {
                    let adj = this.scroll.vscroll.adjustment;
                    adj.value = Math.max(0, y - this.height / 3);
                    return false;
                });
            }
        } else if (!this._didAutoScroll) {
            this._didAutoScroll = true;
            Mainloop.idle_add(() => { this.scroll.vscroll.adjustment.value = 8 * H; return false; });
        }
    }

    on_desklet_clicked() {
        if (this._dayOffset !== 0) this._changeDay(0);
    }

    on_desklet_removed() {
        if (this._refreshTimer) Mainloop.source_remove(this._refreshTimer);
        if (this._nowTimer) Mainloop.source_remove(this._nowTimer);
        if (this._updateTimer) Mainloop.source_remove(this._updateTimer);
        this._refreshTimer = this._nowTimer = this._updateTimer = 0;
    }
}

function main(metadata, deskletId) {
    return new DayCalendarDesklet(metadata, deskletId);
}
__EOF_desklet_js__

cat > "$D/eds_events.py" <<'__EOF_eds_events_py__'
#!/usr/bin/env python3
"""Print one day's calendar events (from Evolution Data Server) as JSON.

Usage: eds_events.py [YYYY-MM-DD] [--refresh]
Google calendars appear here once the account is added in Online Accounts.
"""
import json
import sys
from datetime import datetime, date, timedelta

try:
    import gi
    gi.require_version("EDataServer", "1.2")
    gi.require_version("ECal", "2.0")
    gi.require_version("ICalGLib", "3.0")
    from gi.repository import EDataServer, ECal, ICalGLib
except Exception as e:  # missing packages
    print(json.dumps({"error": "EDS libraries missing: %s. Run install.sh" % e, "events": []}))
    sys.exit(0)


def ical_to_ts(t, fallback_zone):
    """ICalTime -> unix timestamp (local time for dates / floating times)."""
    if t.is_date() or (t.get_timezone() is None and not t.is_utc()):
        return datetime(t.get_year(), t.get_month(), t.get_day(),
                        t.get_hour(), t.get_minute(), t.get_second()).timestamp()
    zone = t.get_timezone() or ICalGLib.Timezone.get_utc_timezone()
    return float(t.as_timet_with_zone(zone))


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    do_refresh = "--refresh" in sys.argv
    day = date.fromisoformat(args[0]) if args else date.today()
    day_start = datetime(day.year, day.month, day.day)
    day_end = day_start + timedelta(days=1)
    start_ts, end_ts = int(day_start.timestamp()), int(day_end.timestamp())

    registry = EDataServer.SourceRegistry.new_sync(None)
    sources = registry.list_sources(EDataServer.SOURCE_EXTENSION_CALENDAR)
    events, errors = [], []
    utc = ICalGLib.Timezone.get_utc_timezone()

    for source in sources:
        if not source.get_enabled():
            continue
        ext = source.get_extension(EDataServer.SOURCE_EXTENSION_CALENDAR)
        if not ext.get_selected():
            continue
        color = ext.get_color() or "#4a90d9"
        cal_name = source.get_display_name()
        try:
            client = ECal.Client.connect_sync(source, ECal.ClientSourceType.EVENTS, 15, None)
        except Exception as e:
            errors.append("%s: %s" % (cal_name, e))
            continue

        if do_refresh:
            try:
                client.refresh_sync(None)  # ask the backend (Google) to re-sync now
            except Exception:
                pass

        def add(icomp, istart, iend):
            summary = icomp.get_summary() or "(No title)"
            all_day = istart.is_date()
            s = ical_to_ts(istart, utc)
            e = ical_to_ts(iend, utc) if iend and not iend.is_null_time() else s + 3600
            if e <= start_ts or s >= end_ts:
                return
            events.append({
                "title": summary,
                "start": s,
                "end": e,
                "allDay": bool(all_day),
                "color": color,
                "calendar": cal_name,
                "location": icomp.get_location() or "",
            })

        def on_instance(*cb_args):
            # (icomp, instance_start, instance_end, [user_data], [cancellable])
            add(cb_args[0], cb_args[1], cb_args[2])
            return True

        try:
            client.generate_instances_sync(start_ts, end_ts, None, on_instance)
        except Exception:
            # Fallback without recurrence expansion
            try:
                sexp = '(occur-in-time-range? (make-time "%s") (make-time "%s"))' % (
                    ECal.isodate_from_time_t(start_ts), ECal.isodate_from_time_t(end_ts))
                ok, comps = client.get_object_list_sync(sexp, None)
                for c in comps or []:
                    add(c, c.get_dtstart(), c.get_dtend())
            except Exception as e:
                errors.append("%s: %s" % (cal_name, e))

    events.sort(key=lambda ev: (not ev["allDay"], ev["start"]))
    print(json.dumps({"date": day.isoformat(), "events": events,
                      "error": "; ".join(errors) if errors else None}))


if __name__ == "__main__":
    try:
        main()
    except Exception as e:
        print(json.dumps({"error": str(e), "events": []}))
__EOF_eds_events_py__

chmod +x "$D/eds_events.py"
echo "$VERSION" > "$D/VERSION"

# Keep a copy of this script + an update command
mkdir -p "$HOME/.local/bin"
if [ -f "$0" ] && [ "$(basename "$0")" != "bash" ]; then
    cp "$0" "$D/setup-day-calendar.sh.new" && mv "$D/setup-day-calendar.sh.new" "$D/setup-day-calendar.sh"
else
    curl -fsSL "$UPDATE_URL" -o "$D/setup-day-calendar.sh" || true
fi
cat > "$HOME/.local/bin/day-calendar-update" <<'__EOF_UPD__'
#!/usr/bin/env bash
exec bash "$HOME/.local/share/cinnamon/desklets/gcal-day@desklet/setup-day-calendar.sh" --online-update
__EOF_UPD__
chmod +x "$HOME/.local/bin/day-calendar-update"

# Reload the desklet if it is already on the desktop
dbus-send --session --dest=org.Cinnamon.LookingGlass --type=method_call     /org/Cinnamon/LookingGlass org.Cinnamon.LookingGlass.ReloadExtension     string:"$UUID" string:'DESKLET' >/dev/null 2>&1 || true

echo; echo "Test output:"; python3 "$D/eds_events.py" || true
echo
if [ "$MODE" = "install" ]; then
    echo "Installed v$VERSION."
    echo "Next: 1) Menu > Online Accounts > Google > login (Calendar ON)"
    echo "      2) Right-click desktop > Add Desklets > Day Calendar > Add"
else
    echo "Updated to v$VERSION. Desklet reloaded."
fi
