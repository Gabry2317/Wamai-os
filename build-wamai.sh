#!/usr/bin/env bash
# =============================================================================
#  build-wamai.sh - costruisce le ISO di wamai os (Fedora COSMIC remix)
#
#  Uso:   sudo ./build-wamai.sh [full|lite|both]      (senza argomento: chiede)
#  Opz.:  PROTON_PASS_RPM_URL="https://..." sudo -E ./build-wamai.sh both
#
#  Requisiti: Fedora INSTALLATA (non live) in una VM o su un PC, con internet,
#  almeno 8 GB di RAM e 80 GB liberi (full) o 40 GB (lite).
#  Le ISO finiscono nella cartella ./out
# =============================================================================
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORK="$HERE/work"
OUT="$HERE/out"
ASSETS_DST="/root/wamai-assets"       # percorso che i Kickstart si aspettano

say()  { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }
warn() { printf '\033[1;33m[!] %s\033[0m\n' "$*"; }
die()  { printf '\033[1;31m[x] %s\033[0m\n' "$*" >&2; exit 1; }

# --- 1. Controlli ------------------------------------------------------------
[ "$(id -u)" -eq 0 ] || exec sudo -E bash "$0" "$@"
[ -f /etc/fedora-release ] || die "Serve Fedora (o un derivato) per costruire l'ISO."
if grep -qw rd.live.image /proc/cmdline; then
  die "Sei in una sessione LIVE: installa Fedora sul disco della VM e rilancia da li'."
fi
for f in wamai-os.ks wamai-os-lite.ks assets/wamai-wallpaper.jpg assets/wamai-logo.png; do
  [ -f "$HERE/$f" ] || die "Manca il file: $f"
done

REL="$(rpm -E %fedora)"
MODE="${1:-}"
if [ -z "$MODE" ]; then
  echo "Cosa costruisco?  1) full   2) lite   3) both"
  read -rp "Scelta [1-3]: " c
  case "$c" in 1) MODE=full;; 2) MODE=lite;; 3) MODE=both;; *) die "Scelta non valida";; esac
fi
case "$MODE" in full|lite|both) ;; *) die "Uso: $0 [full|lite|both]";; esac

NEED_GB=40; [ "$MODE" != "lite" ] && NEED_GB=80
mkdir -p "$WORK" "$OUT"
FREE_GB=$(df -BG --output=avail "$WORK" | tail -1 | tr -dc '0-9')
if [ -z "${SKIP_SPACE_CHECK:-}" ] && [ "$FREE_GB" -lt "$NEED_GB" ]; then
  die "Spazio libero ${FREE_GB} GB: ne servono almeno ${NEED_GB} GB (SKIP_SPACE_CHECK=1 per ignorare)."
fi
say "Fedora ${REL} - modalita' ${MODE} - spazio libero ${FREE_GB} GB"

# --- 2. Strumenti di build ---------------------------------------------------
say "Installo gli strumenti (livecd-tools, pykickstart, git)"
dnf install -y livecd-tools pykickstart git squashfs-tools isomd5sum dnf-plugins-core cpio rpm

# livecd-creator richiede SELinux permissivo durante la build
SELINUX_WAS="$(getenforce 2>/dev/null || echo Disabled)"
if [ "$SELINUX_WAS" = "Enforcing" ]; then
  setenforce 0
  trap 'setenforce 1 || true' EXIT
  warn "SELinux messo in Permissive per la durata della build (poi lo ripristino)."
fi

# --- 3. Kickstart ufficiali Fedora -------------------------------------------
# NB: fedora-kickstarts e' stato RITIRATO (dic 2025): Fedora ora usa kiwi e non
# esistono branch f44/f45. Provo, in ordine:
#   1) i repo git (pagure, forge) con il branch f<release> o il fNN piu' recente
#      che contenga fedora-live-cosmic.ks (override: KS_BRANCH=f43)
#   2) il pacchetto RPM spin-kickstarts dai repo Fedora (KS_RPM_REL, default 43)
# I pacchetti dell'ISO restano quelli della release della macchina (${REL}).
KS_DIR="$WORK/fedora-kickstarts"
KS_URLS=("https://pagure.io/fedora-kickstarts.git"
         "https://forge.fedoraproject.org/releng/spin-kickstarts.git"
         "https://forge.fedoraproject.org/releng/fedora-kickstarts.git")

try_git() {   # $1 = url ; esce 0 se in $KS_DIR c'e' fedora-live-cosmic.ks
  local u="$1" b="" cand cf
  rm -rf "$KS_DIR"
  git clone -q "$u" "$KS_DIR" 2>/dev/null || { warn "Clone fallito: $u"; return 1; }
  cd "$KS_DIR"; git fetch --all -q 2>/dev/null || true
  # branch: KS_BRANCH, poi f<release>, poi i fNN piu' recenti con i kickstart live
  for cand in ${KS_BRANCH:-} "f${REL}" $(git branch -r | sed -n 's#^ *origin/\(f[0-9][0-9]*\)$#\1#p' | sort -t f -k2 -n -r); do
    if git cat-file -e "origin/${cand}:fedora-live-base.ks" 2>/dev/null; then b="$cand"; break; fi
  done
  [ -n "$b" ] || { warn "Nessun branch con kickstart live in $u"; return 1; }
  git checkout -q -B "$b" "origin/$b" || return 1
  [ "$b" = "f${REL}" ] || warn "Uso i kickstart del branch ${b} con pacchetti Fedora ${REL}."
  warn "File .ks nel branch ${b}: $(ls *.ks | tr '\n' ' ')"
  if [ ! -f fedora-live-cosmic.ks ]; then
    cf="$(ls *.ks | grep -i cosmic | grep -vi atomic | head -1 || true)"
    if [ -n "$cf" ]; then
      warn "Kickstart COSMIC trovato come ${cf}"
      cp "$cf" fedora-live-cosmic.ks
    else
      warn "Nessun kickstart COSMIC nel repo: genero un fedora-live-cosmic.ks minimale su fedora-live-base.ks"
      cat > fedora-live-cosmic.ks <<'KSEOF'
%include fedora-live-base.ks
%include fedora-live-minimization.ks
%packages
@cosmic-desktop-environment
cosmic-greeter
anaconda
anaconda-install-env-deps
anaconda-live
@anaconda-tools
firefox
-@dial-up
-@input-methods
%end
KSEOF
    fi
  fi
  say "Kickstart: ${u} (${b})"; return 0
}

try_rpm() {
  local r="${KS_RPM_REL:-43}" tmp; tmp="$(mktemp -d)"
  warn "Provo il pacchetto spin-kickstarts dai repo Fedora ${r}"
  ( cd "$tmp" && dnf download --releasever="$r" --repo=fedora --repo=updates spin-kickstarts \
      && rpm2cpio spin-kickstarts-*.rpm | cpio -idm ) >&2 || return 1
  local f; f="$(find "$tmp" -name fedora-live-cosmic.ks | head -1)"
  [ -n "$f" ] || return 1
  rm -rf "$KS_DIR"; mkdir -p "$KS_DIR"; cp "$(dirname "$f")"/*.ks "$KS_DIR"/
  say "Kickstart: pacchetto spin-kickstarts (Fedora ${r})"; return 0
}

say "Scarico i kickstart ufficiali di Fedora"
if [ -f "$KS_DIR/fedora-live-cosmic.ks" ]; then :
else
  got=0
  for u in "${KS_URLS[@]}"; do try_git "$u" && { got=1; break; }; done
  [ "$got" -eq 1 ] || { try_rpm && got=1; } || true
  [ "$got" -eq 1 ] || die "Impossibile ottenere fedora-live-cosmic.ks (vedi i messaggi sopra). Copia nel repo i kickstart f43 e usa KS_DIR."
fi
cd "$KS_DIR"
[ -f fedora-live-cosmic.ks ] || die "fedora-live-cosmic.ks non esiste in ${KS_DIR}."

# --- 4. Sfondo e logo --------------------------------------------------------
say "Copio sfondo e logo in ${ASSETS_DST}"
mkdir -p "$ASSETS_DST"
cp "$HERE/assets/wamai-wallpaper.jpg" "$HERE/assets/wamai-logo.png" "$ASSETS_DST/"

# --- 5. Costruzione ----------------------------------------------------------
build_one() {
  local name="$1" ks="$2"            # es. wamai-os   wamai-os.ks
  say "Preparo ${ks}"
  cp "$HERE/$ks" "$KS_DIR/$ks"
  if [ -n "${PROTON_PASS_RPM_URL:-}" ]; then
    sed -i "s|^PROTON_PASS_RPM_URL=\"\"|PROTON_PASS_RPM_URL=\"${PROTON_PASS_RPM_URL}\"|" "$KS_DIR/$ks"
  fi
  ksflatten -c "$ks" -o "flat-${ks}" -v "F${REL}" 2>/dev/null \
    || ksflatten -c "$ks" -o "flat-${ks}"
  # Dimensione del filesystem root dell'immagine (MB): quella di default dei
  # kickstart Fedora (~4-8 GB) non basta con i pacchetti aggiuntivi.
  local rootsz="${ROOT_SIZE_MB:-16000}"
  if grep -Eq '^part / ' "flat-${ks}"; then
    sed -i -E "s#^(part / .*)--size[= ][0-9]+#\1--size=${rootsz}#" "flat-${ks}"
    grep -Eq "^part / .*--size=${rootsz}" "flat-${ks}" \
      || sed -i -E "s#^(part / .*)\$#\1 --size=${rootsz}#" "flat-${ks}"
  else
    echo "part / --size=${rootsz} --fstype=ext4" >> "flat-${ks}"
  fi
  say "Filesystem root: ${rootsz} MB ($(grep -E '^part / ' "flat-${ks}"))"
  ksvalidator "flat-${ks}" || warn "ksvalidator ha segnalato avvisi (spesso innocui)."

  say "Costruisco ${name} (puo' richiedere da 40 minuti a diverse ore)"
  mkdir -p "$WORK/tmp-${name}" /var/cache/live
  livecd-creator --verbose \
    --config "flat-${ks}" \
    --fslabel "${name}" \
    --releasever "${REL}" \
    --cache /var/cache/live \
    --tmpdir "$WORK/tmp-${name}" \
    2>&1 | tee "$OUT/${name}-build.log"

  local iso; iso="$(ls -t "${name}"*.iso 2>/dev/null | head -1 || true)"
  [ -n "$iso" ] || die "ISO non creata: guarda $OUT/${name}-build.log"
  mv "$iso" "$OUT/${name}-F${REL}.iso"
  ( cd "$OUT" && sha256sum "${name}-F${REL}.iso" > "${name}-F${REL}.iso.sha256" )
  rm -rf "$WORK/tmp-${name}"
  say "Pronta: $OUT/${name}-F${REL}.iso ($(du -h "$OUT/${name}-F${REL}.iso" | cut -f1))"
}

[ "$MODE" = "full" ] || [ "$MODE" = "both" ] && build_one wamai-os wamai-os.ks
[ "$MODE" = "lite" ] || [ "$MODE" = "both" ] && build_one wamai-os-lite wamai-os-lite.ks

say "Finito. ISO in: $OUT"
echo "Provala in una VM prima di scriverla su una chiavetta (balenaEtcher, Fedora Media Writer o dd)."
echo "Nel log cerca 'No match for argument' per vedere i pacchetti non trovati."
