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
