#!/bin/bash
# Keep the xrdp PipeWire sink available and move active streams to it.
RUNTIME=/run/user/1002
export XDG_RUNTIME_DIR="$RUNTIME"
export DBUS_SESSION_BUS_ADDRESS="unix:path=$RUNTIME/bus"
export HOME="/home/$(id -un)"
LOG=/tmp/xrdp-audio-watch.log

log() {
  echo "$(date -Is) $*" >> "$LOG" 2>/dev/null || true
}

log "watcher started"

while true; do
  if ! pgrep -x pipewire >/dev/null 2>&1; then
    log "starting pipewire"
    nohup pipewire >>/tmp/pipewire-watch.log 2>&1 &
    sleep 3
  fi
  if ! pgrep -x pipewire-pulse >/dev/null 2>&1; then
    log "starting pipewire-pulse"
    nohup pipewire-pulse >>/tmp/pipewire-pulse-watch.log 2>&1 &
    sleep 2
  fi
  if ! pgrep -x wireplumber >/dev/null 2>&1; then
    log "starting wireplumber"
    nohup wireplumber >>/tmp/wireplumber-watch.log 2>&1 &
    sleep 2
  fi

  for p in $(pgrep -x xrdp-chansrv 2>/dev/null); do
    env_file="/proc/$p/environ"
    display=$(tr '\0' '\n' < "$env_file" 2>/dev/null | sed -n 's/^DISPLAY=//p')
    session=$(tr '\0' '\n' < "$env_file" 2>/dev/null | sed -n 's/^XRDP_SESSION=//p')
    sockpath=$(tr '\0' '\n' < "$env_file" 2>/dev/null | sed -n 's/^XRDP_SOCKET_PATH=//p')
    display_num=${display#:}
    display_num=${display_num%%.*}
    display=":$display_num"

    audio_out="$sockpath/xrdp_chansrv_audio_out_socket_$display_num"
    audio_in="$sockpath/xrdp_chansrv_audio_in_socket_$display_num"
    if [ -n "$sockpath" ] && [ -S "$audio_out" ]; then
      chmod 666 "$audio_out" "$audio_in" 2>/dev/null || true

      if ! pactl list short sinks 2>/dev/null | grep -q 'xrdp-sink'; then
        log "loading xrdp module for display=$display session=$session"
        DISPLAY="$display" \
        XRDP_SESSION="$session" \
        XRDP_SOCKET_PATH="$sockpath" \
          /usr/libexec/pipewire-module-xrdp/load_pw_modules.sh >>"$LOG" 2>&1 || true
        sleep 3
      fi

      pactl set-default-sink xrdp-sink >/dev/null 2>&1 || true
      for id in $(pactl list short sink-inputs 2>/dev/null | awk '{print $1}'); do
        pactl move-sink-input "$id" xrdp-sink >/dev/null 2>&1 || true
      done
    fi
  done

  sleep 5
done
