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
firmware-libertas
firmware-zd1211
firmware-ti-connectivity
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
wpasupplicant
iw
wireless-regdb
libpam-systemd
dbus-user-session
udisks2
upower
xdg-utils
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
systemctl enable wpa_supplicant.service 2>/dev/null || true
cat > /etc/systemd/system/wifi-unblock.service << 'EOT'
[Unit]
Description=Desbloquear rádios Wi-Fi no boot
Before=NetworkManager.service
[Service]
Type=oneshot
ExecStart=/usr/sbin/rfkill unblock wifi
[Install]
WantedBy=multi-user.target
EOT
systemctl enable wifi-unblock.service 2>/dev/null || true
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
# --- Hook 5 (binário): visual do menu de boot ---
cat > config/hooks/normal/0910-bootlook.hook.binary << 'EOF_LOOK'
#!/bin/bash
# Visual do menu de boot da MinhaDistro (best-effort: nunca quebra o build)
set +e
if [ -d binary/isolinux ]; then
  base64 -d > binary/isolinux/splash.png << 'B64'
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
B64
  for f in binary/isolinux/menu.cfg binary/isolinux/stdmenu.cfg; do
    [ -f "$f" ] && sed -i 's/^menu title .*/menu title MinhaDistro/' "$f"
  done
  if [ -f binary/isolinux/stdmenu.cfg ]; then
    cat >> binary/isolinux/stdmenu.cfg << 'CFG'

menu vshift 9
menu rows 10
menu color screen  37;40 #80ffffff #00000000 std
menu color border  30;44 #ff66ccff #00000000 std
menu color title   1;36;44 #ff66ccff #00000000 std
menu color unsel   37;44 #ffdddddd #00000000 std
menu color sel     7;37;40 #ff000000 #ff66ccff all
menu color hotkey  1;37;44 #ff66ccff #00000000 std
menu color tabmsg  31;40 #80ffffff #00000000 std
CFG
  fi
  [ -f binary/isolinux/live.cfg ] && sed -i 's/Live system/MinhaDistro/g' binary/isolinux/live.cfg
fi
if [ -f binary/boot/grub/grub.cfg ]; then
  sed -i 's/Live system/MinhaDistro/g' binary/boot/grub/grub.cfg
fi
if [ -f binary/boot/grub/theme.cfg ]; then
  cat >> binary/boot/grub/theme.cfg << 'CFG'
set menu_color_normal=white/black
set menu_color_highlight=black/cyan
CFG
fi
exit 0
EOF_LOOK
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
