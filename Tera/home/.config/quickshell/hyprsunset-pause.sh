#!/bin/sh
set -eu

service=hyprsunset.service
resume_unit=ember-hyprsunset-resume
timer=$resume_unit.timer
config=${XDG_CONFIG_HOME:-$HOME/.config}/hypr/hyprsunset.conf

# Prints "filter" when the hyprsunset profile in effect right now changes
# the screen colour, or "identity" when it does not. The schedule is read
# from hyprsunset.conf each time, so editing the profile times there also
# changes when the button shows.
profile_now() {
    [ -r "$config" ] || { echo filter; return; }
    now=$(date +%H:%M)
    awk -v now="$now" '
        function mins(t,  a) { split(t, a, ":"); return a[1] * 60 + a[2] }
        { sub(/#.*/, "") }
        /^[ \t]*profile[ \t]*\{/ { inside = 1; t = ""; id = 0; next }
        inside && /^[ \t]*\}/ {
            if (t != "") { n++; tm[n] = mins(t); ident[n] = id }
            inside = 0; next
        }
        inside && /^[ \t]*time[ \t]*=/ { v = $0; sub(/^[^=]*=[ \t]*/, "", v); gsub(/[ \t]/, "", v); t = v }
        inside && /^[ \t]*identity[ \t]*=[ \t]*true/ { id = 1 }
        END {
            if (n == 0) { print "filter"; exit }
            cur = mins(now); best = -1; latest = -1
            for (i = 1; i <= n; i++) {
                if (tm[i] <= cur && (best < 0 || tm[i] >= tm[best])) best = i
                if (latest < 0 || tm[i] >= tm[latest]) latest = i
            }
            if (best < 0) best = latest
            print ident[best] ? "identity" : "filter"
        }
    ' "$config"
}

show_status() {
    if systemctl --user is-active --quiet "$timer"; then
        echo paused
    elif systemctl --user is-active --quiet "$service"; then
        if [ "$(profile_now)" = identity ]; then echo daytime; else echo scheduled; fi
    else
        echo unavailable
    fi
}

case "${1:-}" in
    status)
        show_status
        ;;
    toggle)
        exec 9>"${XDG_RUNTIME_DIR:?}/ember-hyprsunset.lock"
        flock 9

        if systemctl --user is-active --quiet "$timer"; then
            systemctl --user start "$service"
            systemctl --user stop "$timer"
        elif systemctl --user is-active --quiet "$service" && [ "$(profile_now)" != identity ]; then
            resume_at=$(($(date +%s) + 3600))
            # Arm the resume before stopping the filter. A calendar timer
            # can still fire on wake if the deadline passed during suspend.
            systemd-run --user --quiet --collect --unit="$resume_unit" --on-calendar="@$resume_at" \
                --timer-property=AccuracySec=1s \
                --timer-property=RemainAfterElapse=no \
                --timer-property=PartOf=graphical-session.target \
                /usr/bin/systemctl --user start "$service"
            if ! systemctl --user stop "$service"; then
                systemctl --user stop "$timer"
                exit 1
            fi
        fi

        show_status
        ;;
    *) exit 2 ;;
esac
