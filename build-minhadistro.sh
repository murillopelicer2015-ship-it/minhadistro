#!/usr/bin/env bash
# MinhaDistro - build automatizado (Debian 12 Bookworm, live-build, amd64)
# Uso: sudo ./build-minhadistro.sh        (host Debian/Ubuntu com internet, ~15 GB livres)
set -euo pipefail
[ "$(id -u)" -eq 0 ] || { echo "Execute com sudo."; exit 1; }

WORK="${WORK:-$HOME/distro-build}"
[ -n "${SUDO_USER:-}" ] && WORK="$(getent passwd "$SUDO_USER" | cut -d: -f6)/distro-build"

echo "==> [1/5] Verificando sistema e instalando dependências"
. /etc/os-release; echo "Host: $PRETTY_NAME | $(uname -m) | RAM: $(free -m | awk '/Mem/{print $2}') MB"
df -h "$(dirname "$WORK")" | tail -1
apt-get update
apt-get install -y live-build debootstrap debian-archive-keyring xorriso squashfs-tools \
  syslinux syslinux-utils isolinux mtools dosfstools grub-pc-bin grub-efi-amd64-bin qemu-system-x86 || true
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
# Vídeo (Ivy Bridge / Intel HD)
xserver-xorg-video-intel
mesa-utils
mesa-va-drivers
i965-va-driver
vainfo
libgl1-mesa-dri
# Xorg + sessão
xorg
xserver-xorg-input-libinput
lightdm
lightdm-gtk-greeter
openbox
obconf
tint2
pcmanfm
lxterminal
rofi
feh
x11-xserver-utils
policykit-1-gnome
gvfs
gvfs-backends
fonts-dejavu-core
fonts-noto-core
adwaita-icon-theme
# Rede / áudio
network-manager
network-manager-gnome
alsa-utils
pulseaudio
volumeicon-alsa
pavucontrol
# Memória
zram-tools
# Instalador
calamares
calamares-settings-debian
EOF

echo "==> [4/5] Hooks e arquivos de sistema"
mkdir -p config/hooks/normal \
  config/includes.chroot/etc/skel/.config/openbox \
  config/includes.chroot/etc/skel/.config/tint2 \
  config/includes.chroot/etc/lightdm/lightdm.conf.d \
  config/includes.chroot/etc/default

# --- Autologin LightDM + sessão Openbox ---
cat > config/includes.chroot/etc/lightdm/lightdm.conf.d/50-minhadistro.conf << 'EOF'
[Seat:*]
autologin-user=live
autologin-user-timeout=0
autologin-session=openbox
user-session=openbox
EOF

# --- ZRAM: zstd, 50% da RAM ---
cat > config/includes.chroot/etc/default/zramswap << 'EOF'
ALGO=zstd
PERCENT=50
PRIORITY=100
EOF

# --- Openbox autostart ---
cat > config/includes.chroot/etc/skel/.config/openbox/autostart << 'EOF'
xsetroot -solid "#1e1e2e" &
(command -v feh >/dev/null && [ -f /usr/share/backgrounds/minhadistro.png ] && feh --bg-fill /usr/share/backgrounds/minhadistro.png) &
tint2 &
nm-applet &
volumeicon &
/usr/lib/policykit-1-gnome/polkit-gnome-authentication-agent-1 &
EOF

cat > config/includes.chroot/etc/skel/.config/openbox/menu.xml << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<openbox_menu xmlns="http://openbox.org/3.4/menu">
<menu id="root-menu" label="MinhaDistro">
  <item label="Terminal"><action name="Execute"><command>lxterminal</command></action></item>
  <item label="Arquivos"><action name="Execute"><command>pcmanfm</command></action></item>
  <item label="Aplicativos"><action name="Execute"><command>rofi -show drun</command></action></item>
  <item label="Instalar MinhaDistro"><action name="Execute"><command>pkexec calamares</command></action></item>
  <separator/>
  <item label="Reiniciar Openbox"><action name="Reconfigure"/></item>
  <item label="Sair"><action name="Exit"/></item>
</menu>
</openbox_menu>
EOF

# Atalhos: Super = rofi, Super+E = arquivos, Super+T = terminal
cat > config/includes.chroot/etc/skel/.config/openbox/rc.xml << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<openbox_config xmlns="http://openbox.org/3.4/">
  <keyboard>
    <keybind key="W-space"><action name="Execute"><command>rofi -show drun</command></action></keybind>
    <keybind key="W-e"><action name="Execute"><command>pcmanfm</command></action></keybind>
    <keybind key="W-t"><action name="Execute"><command>lxterminal</command></action></keybind>
    <keybind key="A-F4"><action name="Close"/></keybind>
  </keyboard>
  <mouse><context name="Root"><mousebind button="Right" action="Press"><action name="ShowMenu"><menu>root-menu</menu></action></mousebind></context></mouse>
</openbox_config>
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
cat > /etc/X11/xorg.conf.d/20-intel.conf << 'EOT'
Section "Device"
    Identifier "Intel Graphics"
    Driver     "intel"
    Option     "AccelMethod" "sna"
    Option     "TearFree"    "true"
EndSection
EOT
echo 'LIBVA_DRIVER_NAME=i965' >> /etc/environment
# tint2 padrão para novos usuários
cp /usr/share/doc/tint2/examples/tint2rc /etc/skel/.config/tint2/tint2rc 2>/dev/null || \
  cp /etc/xdg/tint2/tint2rc /etc/skel/.config/tint2/tint2rc 2>/dev/null || true
# Limpeza para reduzir ISO
apt-get clean; rm -rf /var/lib/apt/lists/* /usr/share/doc/* /usr/share/man/* 2>/dev/null || true
EOF
chmod +x config/hooks/normal/*.hook.chroot

echo "==> [5/5] Executando lb build (pode levar 20-60 min)"
lb build 2>&1 | tee build.log
ISO="$(ls -1 "$WORK"/*.iso 2>/dev/null | head -1 || true)"
[ -n "$ISO" ] || { echo "Falha: ISO não gerada. Veja $WORK/build.log"; exit 1; }
[ -n "${SUDO_USER:-}" ] && chown -R "$SUDO_USER" "$WORK"
echo
echo "ISO gerada: $ISO ($(du -h "$ISO" | cut -f1))"
echo "Testar:  qemu-system-x86_64 -enable-kvm -m 4096 -smp 2 -cpu host -vga virtio -cdrom \"$ISO\""
echo "Gravar:  sudo dd if=\"$ISO\" of=/dev/sdX bs=4M status=progress conv=fsync"
