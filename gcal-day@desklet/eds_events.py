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
