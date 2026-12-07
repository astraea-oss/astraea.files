#!/bin/sh
set -eu

service=hyprsunset.service
resume_unit=ember-hyprsunset-resume
timer=$resume_unit.timer

show_status() {
    if systemctl --user is-active --quiet "$timer"; then
        echo paused
    elif systemctl --user is-active --quiet "$service"; then
        echo scheduled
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
        elif systemctl --user is-active --quiet "$service"; then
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
