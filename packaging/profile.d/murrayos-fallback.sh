# /etc/profile.d/murrayos-fallback.sh — MurrayOS's fallback commands (fastfetch and neofetch run murrayos-fetch) at the
# END of PATH, so the real package, once installed, comes first (packaging/fallback-bin/fastfetch). Login shells
# read this; the desktop session gets the same PATH from lord-sessiond (src/remote/sess.c).
__murrayos_fallback=/usr/lib/murrayos/fallback-bin
if [ -d "$__murrayos_fallback" ]; then
    case ":$PATH:" in
        *":$__murrayos_fallback:"*) ;;
        *) PATH="${PATH:+$PATH:}$__murrayos_fallback"; export PATH ;;
    esac
fi
unset __murrayos_fallback
