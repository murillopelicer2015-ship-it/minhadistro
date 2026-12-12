#!/usr/bin/env bash
# MinhaDistro - build automatizado (Debian 12 Bookworm, live-build, amd64)
# Uso: sudo ./build-minhadistro.sh        (host Debian/Ubuntu com internet, ~15 GB livres)
set -euo pipefail
[ "$(id -u)" -eq 0 ] || { echo "Execute com sudo."; exit 1; }

WORK="${WORK:-$HOME/distro-build}"
[ -n "${SUDO_USER:-}" ] && WORK="$(getent passwd "$SUDO_USER" | cut -d: -f6)/distro-build"

echo "==> [1/5] Verificando sistema e instalando dependências"
. /etc/os-release; echo "Host: $PRETTY_NAME | $(uname -m) | RAM: $(awk '/MemTotal/{print int($2/1024)}' /proc/meminfo) MB"
df -h "$(dirname "$WORK")" | tail -1
apt-get update
apt-get install -y live-build debootstrap debian-archive-keyring xorriso squashfs-tools \
  syslinux syslinux-utils isolinux mtools dosfstools grub-pc-bin grub-efi-amd64-bin
# Hosts Ubuntu: live-build precisa conhecer o Debian
if [ "$ID" = "ubuntu" ] && [ ! -e /usr/share/debootstrap/scripts/bookworm ]; then
  ln -s sid /usr/share/debootstrap/scripts/bookworm
fi

echo "==> [2/5] Criando árvore em $WORK"
rm -rf "$WORK"; mkdir -p "$WORK"; cd "$WORK"
lb config \
  --distribution bookworm --architectures amd64 \
  --binary-images iso-hybrid --debian-installer none \
  --archive-areas "main contrib non-free non-free-firmware" \
  --apt-recommends false --memtest none \
  --iso-application "MinhaDistro" --iso-volume "MinhaDistro" --iso-publisher "MinhaDistro" \
  --bootappend-live "boot=live components quiet splash username=live hostname=minhadistro locales=pt_BR.UTF-8 keyboard-layouts=br timezone=America/Sao_Paulo" \
  --linux-flavours amd64 --compression xz --mirror-bootstrap http://deb.debian.org/debian/ \
  --mirror-binary http://deb.debian.org/debian/ \
  --mirror-chroot http://deb.debian.org/debian/ \
  --mirror-chroot-security http://security.debian.org/debian-security \
  --mirror-binary-security http://security.debian.org/debian-security \
  --parent-mirror-bootstrap http://deb.debian.org/debian/ \
  --parent-mirror-chroot http://deb.debian.org/debian/ \
  --parent-mirror-chroot-security http://security.debian.org/debian-security \
  --parent-mirror-binary http://deb.debian.org/debian/ \
  --parent-mirror-binary-security http://security.debian.org/debian-security

echo "==> [3/5] Lista de pacotes"
mkdir -p config/package-lists
cat > config/package-lists/minhadistro.list.chroot << 'EOF'
# Base / kernel / firmware
linux-image-amd64
live-boot
live-config
live-config-systemd
sudo
locales
console-setup
firmware-linux-free
intel-microcode
amd64-microcode
firmware-misc-nonfree
firmware-amd-graphics
firmware-realtek
firmware-atheros
firmware-iwlwifi
firmware-brcm80211
firmware-sof-signed
# Vídeo (Intel, AMD, NVIDIA/nouveau, VMs) - o Xorg escolhe sozinho (modesetting)
xserver-xorg-video-amdgpu
xserver-xorg-video-radeon
xserver-xorg-video-nouveau
xserver-xorg-video-vmware
xserver-xorg-video-qxl
xserver-xorg-video-fbdev
xserver-xorg-video-vesa
mesa-utils
mesa-va-drivers
i965-va-driver
intel-media-va-driver
vainfo
libgl1-mesa-dri
# Xorg + XFCE
xorg
xserver-xorg-input-libinput
dbus-x11
lightdm
lightdm-gtk-greeter
xfce4
xfce4-terminal
xfce4-notifyd
xfce4-power-manager
xfce4-pulseaudio-plugin
xfce4-whiskermenu-plugin
thunar
thunar-volman
mousepad
x11-xserver-utils
policykit-1-gnome
gvfs
gvfs-backends
fonts-dejavu-core
fonts-noto-core
adwaita-icon-theme
firefox-esr
firefox-esr-l10n-pt-br
# Rede / áudio / utilitários
network-manager
network-manager-gnome
alsa-utils
pulseaudio
pavucontrol
rfkill
pciutils
usbutils
# Memória
zram-tools
# Instalador (+ bootloader para o disco)
calamares
calamares-settings-debian
grub-pc-bin
grub-efi-amd64-bin
efibootmgr
os-prober
EOF

echo "==> [4/5] Hooks e arquivos de sistema"
mkdir -p config/hooks/normal \
  config/includes.chroot/etc/live/config.conf.d \
  config/includes.chroot/etc/lightdm/lightdm.conf.d \
  config/includes.chroot/etc/default

# --- LightDM: sessão XFCE (o autologin do usuário é feito pelo live-config) ---
cat > config/includes.chroot/etc/lightdm/lightdm.conf.d/50-minhadistro.conf << 'EOF'
[Seat:*]
user-session=xfce
greeter-hide-users=false
EOF

# --- live-config: usuário e hostname ---
cat > config/includes.chroot/etc/live/config.conf.d/minhadistro.conf << 'EOF'
LIVE_USERNAME="live"
LIVE_USER_FULLNAME="MinhaDistro Live"
LIVE_HOSTNAME="minhadistro"
EOF

# --- ZRAM: zstd, 50% da RAM ---
cat > config/includes.chroot/etc/default/zramswap << 'EOF'
ALGO=zstd
PERCENT=50
PRIORITY=100
EOF

# --- Hook 1: serviços desnecessários ---
cat > config/hooks/normal/0100-disable-services.hook.chroot << 'EOF'
#!/bin/bash
set -e
for s in bluetooth cups cups-browsed avahi-daemon ModemManager apt-daily.timer \
         apt-daily-upgrade.timer man-db.timer e2scrub_all.timer wpa_supplicant-nl80211@ ; do
  systemctl disable "$s" 2>/dev/null || true
  systemctl mask "$s" 2>/dev/null || true
done
systemctl enable zramswap.service 2>/dev/null || true
systemctl enable NetworkManager.service 2>/dev/null || true
EOF

# --- Hook 2: sysctl ---
cat > config/hooks/normal/0200-sysctl.hook.chroot << 'EOF'
#!/bin/bash
set -e
cat >> /etc/sysctl.conf << 'EOT'

# MinhaDistro - priorizar RAM
vm.swappiness=10
vm.vfs_cache_pressure=50
EOT
EOF

# --- Hook 3: branding, usuário, Xorg Intel, ZRAM ---
cat > config/hooks/normal/0300-branding-x11.hook.chroot << 'EOF'
#!/bin/bash
set -e
echo "minhadistro" > /etc/hostname
sed -i 's/^PRETTY_NAME=.*/PRETTY_NAME="MinhaDistro (Debian 12)"/; s/^NAME=.*/NAME="MinhaDistro"/' /etc/os-release || true
echo "MinhaDistro \n \l" > /etc/issue
mkdir -p /etc/X11/xorg.conf.d /usr/share/backgrounds
# senha conhecida para root (login de emergência em tty)
echo 'root:live' | chpasswd
# Limpeza para reduzir ISO
apt-get clean; rm -rf /var/lib/apt/lists/* /usr/share/doc/* /usr/share/man/* 2>/dev/null || true
EOF
# --- Hook 4 (binário): entradas extras no menu de boot ---
cat > config/hooks/normal/0900-bootmenu.hook.binary << 'EOF'
#!/bin/bash
# Adiciona entradas extras (toram e nomodeset) ao menu de boot
set -e
add_syslinux() {  # $1=rótulo $2=parâmetro
  f=binary/isolinux/live.cfg; [ -f "$f" ] || return 0
  awk '/^label /{n++} n==1' "$f" | sed -e "s/^label .*/label $3/" \
    -e "s/menu label .*/menu label $1/" -e '/menu default/d' \
    -e "s/^\([[:space:]]*append .*\)$/\1 $2/" > /tmp/blk.cfg
  { echo; cat /tmp/blk.cfg; } >> "$f"
}
add_grub() {
  f=binary/boot/grub/grub.cfg; [ -f "$f" ] || return 0
  awk '/^menuentry /{n++} n==1{print} n==1 && /^}/{exit}' "$f" | sed \
    -e "s/^menuentry \"[^\"]*\"/menuentry \"$1\"/" \
    -e "s/^\([[:space:]]*linux .*\)$/\1 $2/" > /tmp/blk.cfg
  { echo; cat /tmp/blk.cfg; } >> "$f"
}
add_syslinux "MinhaDistro - carregar na RAM (toram)" "toram" "live-toram"
add_syslinux "MinhaDistro - video seguro (nomodeset)" "nomodeset" "live-nomodeset"
add_grub "MinhaDistro - carregar na RAM (toram)" "toram"
add_grub "MinhaDistro - video seguro (nomodeset)" "nomodeset"
EOF
chmod +x config/hooks/normal/*

echo "==> [5/5] Executando lb build (pode levar 20-60 min)"
lb build 2>&1 | tee build.log
ISO="$(ls -1 "$WORK"/*.iso 2>/dev/null | head -1 || true)"
[ -n "$ISO" ] || { echo "Falha: ISO não gerada. Veja $WORK/build.log"; exit 1; }
[ -n "${SUDO_USER:-}" ] && chown -R "$SUDO_USER" "$WORK"
echo
echo "ISO gerada: $ISO ($(du -h "$ISO" | cut -f1))"
echo "Testar:  qemu-system-x86_64 -enable-kvm -m 4096 -smp 2 -cpu host -vga virtio -cdrom \"$ISO\""
echo "Gravar:  sudo dd if=\"$ISO\" of=/dev/sdX bs=4M status=progress conv=fsync"
