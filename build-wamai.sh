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
dnf install -y livecd-tools pykickstart git squashfs-tools isomd5sum

# livecd-creator richiede SELinux permissivo durante la build
SELINUX_WAS="$(getenforce 2>/dev/null || echo Disabled)"
if [ "$SELINUX_WAS" = "Enforcing" ]; then
  setenforce 0
  trap 'setenforce 1 || true' EXIT
  warn "SELinux messo in Permissive per la durata della build (poi lo ripristino)."
fi

# --- 3. Kickstart ufficiali Fedora -------------------------------------------
# NB: fedora-kickstarts e' stato RITIRATO (dic 2025): Fedora ora usa kiwi e non
# esistono branch f44/f45. L'ultimo branch con fedora-live-cosmic.ks e' f43.
# Lo script usa f${REL} se esiste, altrimenti il branch fNN piu' recente che
# contiene lo spin COSMIC (override: KS_BRANCH=f43). La release di Fedora
# usata per i pacchetti resta quella della macchina/container (${REL}).
KS_DIR="$WORK/fedora-kickstarts"
KS_URLS=("https://pagure.io/fedora-kickstarts.git"
         "https://forge.fedoraproject.org/releng/spin-kickstarts.git")
if [ ! -d "$KS_DIR/.git" ]; then
  say "Scarico i kickstart ufficiali di Fedora"
  ok=0
  for u in "${KS_URLS[@]}"; do
    rm -rf "$KS_DIR"
    if git clone -q "$u" "$KS_DIR"; then ok=1; break; fi
    warn "Clone fallito da $u, provo il prossimo mirror."
  done
  [ "$ok" -eq 1 ] || die "Impossibile scaricare i kickstart."
fi
cd "$KS_DIR"
git fetch --all -q || true

KS_BRANCH="${KS_BRANCH:-}"
if [ -z "$KS_BRANCH" ]; then
  if git cat-file -e "origin/f${REL}:fedora-live-cosmic.ks" 2>/dev/null; then
    KS_BRANCH="f${REL}"
  else
    KS_BRANCH="$(for b in $(git branch -r | sed -n 's#^ *origin/\(f[0-9][0-9]*\)$#\1#p' | sort -t f -k2 -n -r); do
        git cat-file -e "origin/$b:fedora-live-cosmic.ks" 2>/dev/null && { echo "$b"; break; }
      done)"
    [ -n "$KS_BRANCH" ] || die "Nessun branch di fedora-kickstarts contiene fedora-live-cosmic.ks. Branch: $(git branch -r | tr -d ' ' | tr '\n' ' ')"
    warn "Branch f${REL} assente (kickstart ritirati): uso ${KS_BRANCH} con pacchetti Fedora ${REL}."
  fi
fi
git checkout -q -B "$KS_BRANCH" "origin/$KS_BRANCH"
say "Kickstart: branch ${KS_BRANCH}"
[ -f fedora-live-cosmic.ks ] || die "fedora-live-cosmic.ks non esiste nel branch ${KS_BRANCH}."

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
