#!/bin/bash
# ============================================================================
#  L00P//TH13F – Mac-Builder
#  Doppelklick im Finder genügt. Baut die App, installiert sie nach
#  ~/Applications und startet sie.
#
#  Braucht KEINE Xcode-App – nur die kostenlosen Command Line Tools
#  (werden bei Bedarf angeboten). Swift ist dort enthalten.
#
#  Optionen (im Terminal):  --clean   vorher alles neu bauen
# ============================================================================

set -uo pipefail
cd "$(dirname "$0")" || exit 1
ROOT="$PWD"

YEL=$'\e[38;2;244;214;53m'; NEON=$'\e[38;2;255;242;58m'; MINT=$'\e[38;2;56;232;166m'
RED=$'\e[38;2;255;77;94m'; DIM=$'\e[2m'; BOLD=$'\e[1m'; R=$'\e[0m'

BUILD="$ROOT/build"
LOG="$BUILD/builder.log"
mkdir -p "$BUILD"
: > "$LOG"

step() { echo "${YEL}▸${R} $*"; }
ok()   { echo "  ${MINT}✓${R} $*"; }
note() { echo "  ${DIM}$*${R}"; }
die()  {
    echo
    echo "${RED}✕ $*${R}"
    echo "${DIM}  Protokoll: $LOG${R}"
    echo
    read -n1 -rsp "Taste drücken zum Schließen …"
    exit 1
}

# Lange Befehle mit Loop-Spinner und Zeit, Ausgabe ins Protokoll
run() {
    local label="$1"; shift
    "$@" >>"$LOG" 2>&1 &
    local pid=$! t0=$SECONDS frames=("[●   ]" "[ ●  ]" "[  ● ]" "[   ●]" "[  ● ]" "[ ●  ]")
    local i=0
    while kill -0 "$pid" 2>/dev/null; do
        printf "\r  ${NEON}%s${R} %s ${DIM}%ds${R}   " "${frames[i % 6]}" "$label" $((SECONDS - t0))
        i=$((i + 1)); sleep 0.2
    done
    wait "$pid"; local rc=$?
    printf "\r\033[K"
    return $rc
}

clear
echo
echo "  ${BOLD}L00P${YEL}//${R}${BOLD}TH13F${R}  ${DIM}// Mac-Builder${R}"
echo "  ${DIM}sample anything you hear${R}"
echo

CLEAN=0
for a in "$@"; do
    case "$a" in
        --clean) CLEAN=1 ;;
    esac
done

# --- 1. Compiler: Command Line Tools (bringen Swift mit) -------------------------
step "Compiler prüfen"
if ! xcode-select -p >/dev/null 2>&1 || ! xcrun --find swift >/dev/null 2>&1; then
    note "Die Command Line Tools fehlen. macOS öffnet gleich ein Installationsfenster."
    xcode-select --install >/dev/null 2>&1
    die "Bitte die Installation im Fenster abschließen (ca. 5–10 Min.) und den Builder danach erneut starten."
fi
ok "$(xcrun swift --version 2>/dev/null | head -1)"

# --- 2. Neuesten Stand holen (falls per Git/GitHub Desktop geklont) ---------------
if [ -d "$ROOT/.git" ]; then
    step "Neuesten Stand holen"
    if git -C "$ROOT" pull --ff-only >>"$LOG" 2>&1; then
        ok "$(git -C "$ROOT" log --oneline -1)"
    else
        note "Kein Update möglich (offline oder lokale Änderungen) – baue den vorhandenen Stand."
    fi
fi

# --- 3. DSP-Kern testen ----------------------------------------------------------
step "DSP-Kern testen ${DIM}(Tempo, Downbeat, Tonart, Loop-Naht)${R}"
run "teste" bash -c 'C="Sources/TLCore/tl_core.c Sources/TLCore/tl_engine.c Sources/TLCore/tl_extra.c"; for t in core engine extra; do xcrun clang -O2 -std=gnu99 -Wall -ISources/TLCore/include Tests/c/test_$t.c $C -lm -o build/test_$t && ./build/test_$t || exit 1; done' \
    || die "DSP-Test fehlgeschlagen. Schick mir die letzten Zeilen aus dem Protokoll."
ok "$(grep -E '^Tempo' "$LOG" | tail -1)"

# --- 4. Bauen --------------------------------------------------------------------
ARCH="$(uname -m)"
[ "$CLEAN" = 1 ] && rm -rf "$ROOT/.build"
step "Bauen ${DIM}($ARCH, erstes Mal 1–3 Min., danach Sekunden)${R}"
run "baue L00P//TH13F" xcrun swift build -c release --arch "$ARCH" \
    || die "Build fehlgeschlagen. Schick mir die letzten Zeilen aus dem Protokoll."
BIN="$(xcrun swift build -c release --arch "$ARCH" --show-bin-path 2>>"$LOG")/L00PTH13F"
[ -x "$BIN" ] || die "Programmdatei nicht gefunden: $BIN"
ok "fertig gebaut"

# --- 5. App-Bundle + Installieren ------------------------------------------------
APP_BUILD="$BUILD/L00PTH13F.app"
APP="$HOME/Applications/L00PTH13F.app"
step "Installieren"
rm -rf "$APP_BUILD"
mkdir -p "$APP_BUILD/Contents/MacOS" "$APP_BUILD/Contents/Resources" "$HOME/Applications"
cp "$BIN" "$APP_BUILD/Contents/MacOS/L00PTH13F"
cp "$ROOT/Resources/Info.plist" "$APP_BUILD/Contents/Info.plist"
[ -f "$ROOT/Resources/AppIcon.icns" ] && cp "$ROOT/Resources/AppIcon.icns" "$APP_BUILD/Contents/Resources/"
# Feste lokale Signatur: macOS bindet die Erlaubnis "Bildschirm- & Systemaudioaufnahme"
# an die Signatur. Ad-hoc-Signaturen ändern sich bei jedem Build – dann fragt macOS
# jedes Mal neu. Mit einem eigenen Zertifikat bleibt die Erlaubnis über Updates erhalten.
IDENT="L00PTH13F Local Signing"
if ! security find-certificate -c "$IDENT" >/dev/null 2>&1; then
    step "Eigenes Signatur-Zertifikat anlegen ${DIM}(einmalig, macOS fragt nach deinem Passwort)${R}"
    TMPC="$(mktemp -d)"
    cat > "$TMPC/cfg" <<'CFG'
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = L00PTH13F Local Signing
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
CFG
    /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -keyout "$TMPC/key.pem" \
        -out "$TMPC/cert.pem" -config "$TMPC/cfg" >>"$LOG" 2>&1 || die "Zertifikat konnte nicht erzeugt werden."
    /usr/bin/openssl pkcs12 -export -inkey "$TMPC/key.pem" -in "$TMPC/cert.pem" -out "$TMPC/id.p12" \
        -passout pass:l00pth13f >>"$LOG" 2>&1 || die "Zertifikat konnte nicht verpackt werden."
    security import "$TMPC/id.p12" -k "$HOME/Library/Keychains/login.keychain-db" -P l00pth13f \
        -T /usr/bin/codesign >>"$LOG" 2>&1 || die "Zertifikat konnte nicht in den Schlüsselbund."
    security add-trusted-cert -r trustRoot -p codeSign -k "$HOME/Library/Keychains/login.keychain-db" \
        "$TMPC/cert.pem" >>"$LOG" 2>&1 || note "Vertrauen nicht gesetzt – signiere trotzdem."
    rm -rf "$TMPC"
    ok "Zertifikat \"$IDENT\" im Schlüsselbund"
fi
if codesign --force --deep -s "$IDENT" "$APP_BUILD" >>"$LOG" 2>&1; then
    ok "signiert mit \"$IDENT\" – die Aufnahme-Erlaubnis bleibt bei Updates erhalten"
else
    note "Signieren mit eigenem Zertifikat fehlgeschlagen – nehme Ad-hoc-Signatur."
    codesign --force --deep -s - "$APP_BUILD" >>"$LOG" 2>&1 || die "Signieren fehlgeschlagen."
fi
rm -rf "$APP"
ditto "$APP_BUILD" "$APP" || die "App konnte nicht installiert werden."
ok "App → ~/Applications/L00PTH13F.app"

echo
echo "  ${YEL}●${R} ${BOLD}Fertig.${R} L00P//TH13F startet jetzt."
echo "  ${DIM}Beim ersten Start: Bildschirm- & Systemaudioaufnahme erlauben, App neu starten.${R}"
echo "  ${DIM}Nächstes Mal: einfach wieder doppelklicken – holt Updates und baut nur Geändertes.${R}"
echo
open "$APP"
read -n1 -rsp "Taste drücken zum Schließen …"
echo
