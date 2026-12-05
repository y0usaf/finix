{
  config,
  lib,
  pkgs,
  flakeInputs,
  inputPackages,
  ...
}: let
  frameHands = pkgs.writeShellApplication {
    name = "frame-hands";
    runtimeInputs = [pkgs.openssh];
    text = ''
      action="''${1:-toggle}"
      case "$action" in
        on|off|toggle|status) ;;
        *)
          echo "usage: frame-hands [on|off|toggle|status]" >&2
          exit 2
          ;;
      esac
      exec ssh -o ConnectTimeout=3 steam-frame sh -s -- "$action" <<'EOF'
      set -eu
      action="$1"
      conf="$HOME/.config/frame-hand-tracking/handtracking.conf"
      [ -f "$conf" ] || exit 1
      cur=$(sed -nE 's/^[[:space:]]*enabled[[:space:]]*=[[:space:]]*([01]).*/\1/p' "$conf" | tail -n 1)
      cur="''${cur:-1}"
      case "$action" in
        status)
          printf '%s\n' "$cur"
          exit 0
          ;;
        on) next=1 ;;
        off) next=0 ;;
        toggle) next=$((1 - cur)) ;;
      esac
      tmp="$conf.toggle.tmp"
      if grep -qE '^[[:space:]]*enabled[[:space:]]*=' "$conf"; then
        sed -E "s/^([[:space:]]*enabled[[:space:]]*=).*/\1 $next/" "$conf" > "$tmp"
      else
        { cat "$conf"; printf '\nenabled = %d\n' "$next"; } > "$tmp"
      fi
      mv "$tmp" "$conf"
      printf '%s\n' "$next"
      EOF
    '';
  };
in {
  config = lib.mkIf config.hardware.nvidia.enable {
    environment.systemPackages = let
      inherit (inputPackages) mado;
    in [mado.mado-send mado.mado-timing frameHands];
    user.ui.tomoe.extraConfig =
      flakeInputs.mado.lib.tomoe
      + ''
        (setf +mado-bitrate+ 200)
        (setf +mado-keys+
              (append '(("D S C F" "Hold to move the panel you look at around you"
                         (nil "d" "mado-move-up" "mado-stop-up") (nil "s" "mado-move-left" "mado-stop-left")
                         (nil "c" "mado-move-down" "mado-stop-down") (nil "f" "mado-move-right" "mado-stop-right"))
                        ("R" "Centre the headset panels" (nil "r" "mado-home"))
                        ("Shift R" "Make the main panel follow your head, or set it down" ((:shift) "r" "mado-follow"))
                        ("T" "Show or hide the room around you" (nil "t" "mado-passthrough"))
                        ("N" "Toggle hand tracking on the headset" (nil "n" "frame-hands-toggle")))
                      (remove-if (lambda (group)
                                   (some (lambda (bind) (member (third bind) '("mado-move-up" "mado-home" "mado-follow" "mado-passthrough") :test #'equal))
                                         (cddr group)))
                                 +mado-keys+)))
        (define-extension "frame-hands" (:reads (:command) :state nil) (snapshot state event)
          (declare (ignore snapshot))
          (values state
                  (list (define-command "frame-hands-toggle"
                          :description "Headset mode: toggle hand tracking."))
                  (when (and (eq (getf event :type) :command)
                             (equal (getf event :name) "frame-hands-toggle"))
                    (list (launch "${lib.getExe frameHands}")))))
      '';
  };
}
