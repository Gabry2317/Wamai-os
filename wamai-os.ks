# =============================================================================
#  wamai-os.ks  -  remix di Fedora COSMIC (Live ISO con installer Anaconda)
# =============================================================================
#  BASTA LANCIARE:  sudo ./build-wamai.sh  (fa tutto da solo, vedi lo script)
#  Oppure a mano, come segue.
#
#  COME SI COSTRUISCE (su una VM Fedora, almeno 80 GB di disco, 8 GB RAM, root)
#
#    sudo dnf install -y livecd-tools pykickstart git
#    git clone https://pagure.io/fedora-kickstarts.git
#    cd fedora-kickstarts
#    git checkout f$(rpm -E %fedora)          # stesso numero di release della VM
#    ls fedora-live-cosmic.ks                 # deve esistere (spin COSMIC)
#    cp /percorso/wamai-os.ks .
#    sudo mkdir -p /root/wamai-assets
#    sudo cp wamai-wallpaper.jpg wamai-logo.png /root/wamai-assets/
#    ksflatten -c wamai-os.ks -o flat-wamai-os.ks -v F$(rpm -E %fedora)
#    sudo livecd-creator --verbose --config flat-wamai-os.ks \
#         --fslabel wamai-os --cache /var/cache/live \
#         --releasever $(rpm -E %fedora)
#
#  Nel log cerca "No match for argument": sono i pacchetti non trovati nei
#  repo (la build prosegue perche' uso --ignoremissing).
#  Fedora e il suo logo sono marchi registrati: per questo il remix si chiama
#  "wamai os" e usa generic-logos al posto di fedora-logos.
# =============================================================================

%include fedora-live-cosmic.ks

# ---- Lingua, tastiera, fuso orario -----------------------------------------
lang it_IT.UTF-8
keyboard --vckeymap=it --xlayouts='it'
timezone Europe/Rome --utc
firewall --enabled

# ---- Pacchetti dai repository Fedora ---------------------------------------
%packages --ignoremissing
@development-tools
@c-development
@rpm-development-tools

# Sistema, store, filesystem
flatpak
gnome-software
btrfs-progs
snapper
btrfs-assistant
gparted
firewalld
mokutil
akmods
kernel-devel
openssl
langpacks-it
glibc-langpack-it
hunspell-it
fuse
fuse-libs
generic-logos
-fedora-logos

# C / C++ / Qt6
gcc
gcc-c++
clang
clang-tools-extra
lld
lldb
llvm
cmake
ninja-build
meson
ccache
make
autoconf
automake
libtool
pkgconf-pkg-config
gdb
valgrind
strace
perf
qt6-qtbase-devel
qt6-qtdeclarative-devel
qt6-qttools-devel
qt6-qtsvg-devel
qt6-qtmultimedia-devel
qt6-qt5compat-devel
qt6-qtwayland
qt-creator

# Python, Node, Go, Rust
python3
python3-pip
python3-devel
python3-virtualenv
pipx
uv
nodejs
npm
golang
rust
cargo
clippy
rustfmt
rust-analyzer

# Java e JVM
java-17-openjdk-devel
maven
gradle
kotlin
scala

# Altri linguaggi
dotnet-sdk-9.0
dotnet-sdk-10.0
php-cli
composer
ruby
ruby-devel
rubygems
lua
luarocks
perl
perl-devel
zig
nim
ghc
cabal-install
stack
swift-lang

# Game dev
godot
SDL2-devel
SDL3-devel
SFML-devel
vulkan-headers
vulkan-loader-devel
vulkan-tools
vulkan-validation-layers
glslang
glslc
spirv-tools
shaderc

# Rete e debug
wireshark
nmap
tcpdump
usbmuxd
libimobiledevice
libimobiledevice-utils

# Shell e strumenti da terminale
zsh
zsh-autosuggestions
zsh-syntax-highlighting
kitty
starship
git
git-lfs
gh
jq
ripgrep
fd-find
fzf
bat
eza
btop
curl
wget
p7zip
p7zip-plugins
unzip

# Font
jetbrains-mono-fonts
fira-code-fonts

# Windows su Linux
wine
winetricks
gamemode
%end

# ---- Prima passata: copia di sfondo e logo dalla macchina di build ---------
%post --nochroot
ROOT="${INSTALL_ROOT:-/mnt/sysimage}"
mkdir -p "$ROOT/usr/share/wamai" "$ROOT/usr/share/backgrounds/wamai"
cp /root/wamai-assets/wamai-wallpaper.jpg "$ROOT/usr/share/backgrounds/wamai/wamai-wallpaper.jpg"
cp /root/wamai-assets/wamai-logo.png "$ROOT/usr/share/wamai/wamai-logo.png"
%end

# ---- Repository esterni e software non presente in Fedora ------------------
%post --log=/root/wamai-post-repos.log
set -x
REL=$(rpm -E %fedora)

# RPM Fusion (free + nonfree), codec, NVIDIA, Steam, Audacity
dnf install -y \
  "https://mirrors.rpmfusion.org/free/fedora/rpmfusion-free-release-${REL}.noarch.rpm" \
  "https://mirrors.rpmfusion.org/nonfree/fedora/rpmfusion-nonfree-release-${REL}.noarch.rpm" || true
dnf swap -y ffmpeg-free ffmpeg --allowerasing || true
dnf install -y --setopt=strict=0 gstreamer1-plugins-bad-freeworld gstreamer1-plugins-ugly gstreamer1-libav \
  mesa-va-drivers-freeworld mesa-vdpau-drivers-freeworld || true
dnf install -y --setopt=strict=0 akmod-nvidia xorg-x11-drv-nvidia-cuda xorg-x11-drv-nvidia-power nvidia-vaapi-driver || true
dnf install -y steam || true
dnf install -y audacity-freeworld || dnf install -y audacity || true

# Terra (pacchetti extra)
dnf install -y --nogpgcheck --repofrompath "terra,https://repos.fyralabs.com/terra${REL}" terra-release || true

# Docker CE
cat > /etc/yum.repos.d/docker-ce.repo <<'EOF'
[docker-ce-stable]
name=Docker CE Stable
baseurl=https://download.docker.com/linux/fedora/$releasever/$basearch/stable
enabled=1
gpgcheck=1
gpgkey=https://download.docker.com/linux/fedora/gpg
EOF
dnf install -y --setopt=strict=0 docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin || true

# Visual Studio Code
rpm --import https://packages.microsoft.com/keys/microsoft.asc || true
cat > /etc/yum.repos.d/vscode.repo <<'EOF'
[code]
name=Visual Studio Code
baseurl=https://packages.microsoft.com/yumrepos/vscode
enabled=1
gpgcheck=1
gpgkey=https://packages.microsoft.com/keys/microsoft.asc
EOF
dnf install -y code || true

# Suite PhotoCraft (alternative open source ad Adobe: ancora in alpha)
for app in photocraft vectorcraft filmcraft lightcraft; do
  url=$(curl -fsSL "https://api.github.com/repos/storytold/${app}/releases/latest" \
        | grep -o 'https://[^"]*linux-x86_64\.rpm' | head -1)
  if [ -n "$url" ]; then dnf install -y "$url" || echo "WARN: ${app} non installato"; \
  else echo "WARN: nessun .rpm trovato per ${app}"; fi
done

# Proton Pass: incolla qui l'URL del .rpm preso da
# https://proton.me/support/set-up-proton-pass-linux  (lascia vuoto per saltarlo)
PROTON_PASS_RPM_URL=""
if [ -n "$PROTON_PASS_RPM_URL" ]; then
  curl -fL "$PROTON_PASS_RPM_URL" -o /tmp/ProtonPass.rpm && dnf install -y /tmp/ProtonPass.rpm || true
  rm -f /tmp/ProtonPass.rpm
fi

# xtool (build e deploy di app iOS con SwiftPM)
curl -fL "https://github.com/xtool-org/xtool/releases/latest/download/xtool-x86_64.AppImage" \
  -o /usr/local/bin/xtool && chmod +x /usr/local/bin/xtool || true

# Nerd Font (JetBrains Mono)
mkdir -p /usr/share/fonts/nerd-jetbrains
curl -fL "https://github.com/ryanoasis/nerd-fonts/releases/latest/download/JetBrainsMono.tar.xz" \
  | tar -xJ -C /usr/share/fonts/nerd-jetbrains || true
fc-cache -f || true

# Flathub attivo a livello di sistema
flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo || true

dnf clean all
%end

# ---- Servizi, branding, dotfiles, script di primo avvio --------------------
%post --log=/root/wamai-post-config.log
set -x

# Servizi
systemctl enable firewalld || true
systemctl enable docker.service || true
systemctl enable usbmuxd.service || true

# Aggiornamento automatico dei Flatpak (ogni giorno)
cat > /etc/systemd/system/wamai-flatpak-update.service <<'EOF'
[Unit]
Description=Aggiorna i Flatpak di wamai os
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=/usr/bin/flatpak update -y --noninteractive
EOF
cat > /etc/systemd/system/wamai-flatpak-update.timer <<'EOF'
[Unit]
Description=Aggiornamento giornaliero dei Flatpak

[Timer]
OnBootSec=10min
OnUnitActiveSec=1d
Persistent=true

[Install]
WantedBy=timers.target
EOF
systemctl enable wamai-flatpak-update.timer || true

# Lingua e tastiera di sistema
echo 'LANG=it_IT.UTF-8' > /etc/locale.conf
echo 'KEYMAP=it' > /etc/vconsole.conf

# Anaconda: Btrfs come filesystem di default
mkdir -p /etc/anaconda/conf.d
cat > /etc/anaconda/conf.d/90-wamai.conf <<'EOF'
[Storage]
default_scheme = BTRFS
file_system_type = btrfs
EOF

# Identita' del sistema (niente marchio Fedora)
sed -i \
  -e 's/^NAME=.*/NAME="wamai os"/' \
  -e 's/^PRETTY_NAME=.*/PRETTY_NAME="wamai os (basato su Fedora)"/' \
  -e 's/^ID=.*/ID=wamai/' \
  -e 's/^LOGO=.*/LOGO=wamai-logo/' \
  -e 's/^VARIANT=.*/VARIANT="COSMIC"/' \
  /usr/lib/os-release || true
grep -q '^ID_LIKE=' /usr/lib/os-release || echo 'ID_LIKE="fedora"' >> /usr/lib/os-release
grep -q '^LOGO=' /usr/lib/os-release || echo 'LOGO=wamai-logo' >> /usr/lib/os-release
echo "wamai os" > /etc/issue
echo >> /etc/issue

# Logo: icona di sistema e sfondo
for s in 512 256 128 64 48; do
  mkdir -p /usr/share/icons/hicolor/${s}x${s}/apps
  cp /usr/share/wamai/wamai-logo.png /usr/share/icons/hicolor/${s}x${s}/apps/wamai-logo.png
done
cp /usr/share/wamai/wamai-logo.png /usr/share/pixmaps/wamai-logo.png
[ -d /usr/share/anaconda/pixmaps ] && cp /usr/share/wamai/wamai-logo.png /usr/share/anaconda/pixmaps/sidebar-logo.png
gtk-update-icon-cache -f /usr/share/icons/hicolor 2>/dev/null || true

# ---- Dotfiles in /etc/skel (utente live e nuovi utenti) ---------------------
mkdir -p /etc/skel/.config/kitty /etc/skel/.config/cosmic

cat > /etc/skel/.zshrc <<'EOF'
export PATH="$HOME/.local/bin:$HOME/.cargo/bin:$HOME/go/bin:$HOME/.dotnet/tools:$PATH"
export DOTNET_CLI_TELEMETRY_OPTOUT=1
export EDITOR=nano

HISTFILE=~/.zsh_history
HISTSIZE=50000
SAVEHIST=50000
setopt SHARE_HISTORY HIST_IGNORE_DUPS AUTO_CD

autoload -Uz compinit && compinit
[ -f /usr/share/zsh-autosuggestions/zsh-autosuggestions.zsh ] && source /usr/share/zsh-autosuggestions/zsh-autosuggestions.zsh
[ -f /usr/share/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh ] && source /usr/share/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh

command -v eza >/dev/null && alias ls='eza --icons' && alias ll='eza -la --icons'
[ -f "$HOME/.sdkman/bin/sdkman-init.sh" ] && source "$HOME/.sdkman/bin/sdkman-init.sh"

command -v starship >/dev/null && eval "$(starship init zsh)"
EOF

cat > /etc/skel/.config/kitty/kitty.conf <<'EOF'
shell zsh
font_family JetBrainsMono Nerd Font
font_size 11.5
background_opacity 0.95
background #0b1020
foreground #d7e3ff
cursor #5fd7ff
selection_background #1d3a6b
tab_bar_style powerline
enable_audio_bell no
EOF

cat > /etc/skel/.config/starship.toml <<'EOF'
add_newline = true

[character]
success_symbol = "[❯](bold cyan)"
error_symbol = "[❯](bold red)"

[directory]
truncation_length = 3
EOF

# COSMIC: sfondo wamai e tema scuro (formato RON, da verificare al primo test)
mkdir -p /etc/skel/.config/cosmic/com.system76.CosmicBackground/v1
cat > /etc/skel/.config/cosmic/com.system76.CosmicBackground/v1/all <<'EOF'
(
    output: "all",
    source: Path("/usr/share/backgrounds/wamai/wamai-wallpaper.jpg"),
    filter_by_theme: false,
    rotation_frequency: 300,
    filter_method: Lanczos,
    scaling_mode: Zoom,
    sampling_method: Alphanumeric,
)
EOF
echo -n 'true' > /etc/skel/.config/cosmic/com.system76.CosmicBackground/v1/same-on-all
mkdir -p /etc/skel/.config/cosmic/com.system76.CosmicTheme.Mode/v1
echo -n 'true' > /etc/skel/.config/cosmic/com.system76.CosmicTheme.Mode/v1/is_dark

# ---- Script di configurazione al primo accesso ------------------------------
cat > /usr/local/bin/wamai-first-setup <<'EOF'
#!/bin/bash
# Si avvia da solo al primo accesso dopo l'installazione (non nella sessione live).
if grep -qw rd.live.image /proc/cmdline; then exit 0; fi
FLAG="$HOME/.config/wamai/first-setup-done"
[ -f "$FLAG" ] && exit 0

echo "=== wamai os: configurazione iniziale ==="
echo "Ti chiedero' la password di sudo un paio di volte."
echo

# Shell e gruppi
[ "$(basename "$SHELL")" != "zsh" ] && chsh -s /bin/zsh
for g in docker wireshark dialout; do getent group "$g" >/dev/null && sudo usermod -aG "$g" "$USER"; done

# Flathub + OnlyOffice
flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
flatpak install -y --noninteractive flathub org.onlyoffice.desktopeditors

# Snapshot Btrfs con Snapper
if [ "$(findmnt -no FSTYPE /)" = "btrfs" ]; then
  sudo snapper -c root create-config / 2>/dev/null
  sudo systemctl enable --now snapper-timeline.timer snapper-cleanup.timer
fi

# NVIDIA + Secure Boot: ogni macchina genera la propria chiave
REBOOT=0
if lspci | grep -qi nvidia; then
  if mokutil --sb-state 2>/dev/null | grep -qi "enabled"; then
    sudo kmodgenca -a
    echo
    echo ">>> Secure Boot attivo: scegli una password TEMPORANEA per registrare la chiave."
    echo ">>> Al prossimo riavvio comparira' la schermata blu MOK: 'Enroll MOK' -> 'Continue' -> password."
    sudo mokutil --import /etc/pki/akmods/certs/public_key.der
    REBOOT=1
  fi
  sudo akmods --force
  sudo dracut --force
fi

# Kotlin e Scala via SDKMAN se non sono arrivati dai repo
if ! command -v kotlin >/dev/null || ! command -v scala >/dev/null; then
  curl -s https://get.sdkman.io | bash
  source "$HOME/.sdkman/bin/sdkman-init.sh"
  command -v kotlin >/dev/null || sdk install kotlin
  command -v scala  >/dev/null || sdk install scala
fi

echo
command -v swift >/dev/null && echo "Swift OK. Per xtool: scarica Xcode.xip da Apple e lancia 'xtool setup'." \
  || echo "Swift non trovato: installa la toolchain da swift.org, poi lancia 'xtool setup'."

mkdir -p "$(dirname "$FLAG")" && touch "$FLAG"
echo
[ "$REBOOT" = "1" ] && echo "Riavvia ora per completare la registrazione della chiave NVIDIA." || echo "Fatto. Un riavvio e' consigliato."
read -rp "Premi Invio per chiudere..."
EOF
chmod +x /usr/local/bin/wamai-first-setup

mkdir -p /etc/xdg/autostart
cat > /etc/xdg/autostart/wamai-first-setup.desktop <<'EOF'
[Desktop Entry]
Type=Application
Name=wamai os - configurazione iniziale
Exec=kitty -e /usr/local/bin/wamai-first-setup
Icon=wamai-logo
Terminal=false
EOF
%end
