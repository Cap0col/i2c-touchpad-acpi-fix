#!/usr/bin/env bash
# Instala el metodo ACPI FMCN que falta para el touchpad I2C (ver README.md
# de esta carpeta para el metodo completo y como adaptarlo a tu equipo).
# Soporta Debian/Kali/Ubuntu (initramfs-tools). Para Arch/CachyOS/mkinitcpio
# o GRUB en otras distros, ve la seccion "Otros bootloaders" del README:
# el principio es el mismo, solo cambia como le pasas el cpio extra al kernel.
#
# Uso:
#   sudo bash instalar.sh                 # usa tpfix.aml (el de este HP)
#   sudo bash instalar.sh mi-tpfix.aml    # usa el que genero diagnosticar.sh
[[ $EUID -eq 0 ]] || exec sudo bash "$0" "$@"
set -e
dir=$(dirname "$(readlink -f "$0")")
origen="${1:-$dir/tpfix.aml}"
[[ "$origen" = /* ]] || origen="$dir/$origen"

command -v update-initramfs >/dev/null 2>&1 || {
  echo "Este instalador usa initramfs-tools (Debian/Kali/Ubuntu)." >&2
  echo "En Arch/CachyOS u otra distro, sigue el README.md a mano." >&2
  exit 1
}

[[ -f "$origen" ]] || { echo "Falta $origen (compilalo con iasl primero, o corre diagnosticar.sh)."; exit 1; }

install -d -m755 /usr/local/share/acpi-tpfix
install -m644 "$origen" /usr/local/share/acpi-tpfix/tpfix.aml

mkdir -p /etc/initramfs/post-update.d
cat > /etc/initramfs/post-update.d/tpfix-acpi-prepend <<'HOOK'
#!/bin/sh
# Antepone (SIN comprimir) la tabla ACPI al initrd ya generado.
#
# drivers/acpi/tables.c:acpi_table_upgrade() usa find_cpio_data(), que
# parsea bytes CRUDOS de un archivo cpio y no descomprime nada. Un hook
# normal de initramfs-tools mete el archivo dentro del cpio final, que
# termina comprimido como un solo bloque: el kernel nunca lo encuentra
# y el "arreglo" queda instalado pero sin efecto, en silencio (sin error
# en dmesg). Por eso esto corre en post-update.d, DESPUES de que
# update-initramfs ya genero el initrd comprimido: construye un cpio
# "newc" aparte, sin comprimir, con solo kernel/firmware/acpi/tpfix.aml,
# y lo concatena ANTES del initrd real.
set -e
initramfs="$2"
src=/usr/local/share/acpi-tpfix/tpfix.aml
[ -f "$src" ] || exit 0
[ -f "$initramfs" ] || exit 0
workdir=$(mktemp -d)
trap 'rm -rf "$workdir"' EXIT
mkdir -p "$workdir/kernel/firmware/acpi"
cp "$src" "$workdir/kernel/firmware/acpi/tpfix.aml"
( cd "$workdir" && find kernel | cpio -o -H newc --quiet ) > "$workdir/override.cpio"
cat "$workdir/override.cpio" "$initramfs" > "$initramfs.tpfix.$$"
mv "$initramfs.tpfix.$$" "$initramfs"
HOOK
chmod 755 /etc/initramfs/post-update.d/tpfix-acpi-prepend

update-initramfs -u -k all

echo
echo "Instalado. Para comprobar que quedo SIN COMPRIMIR al principio del initrd:"
echo '  head -c 4096 /boot/initrd.img-$(uname -r) | strings | grep -i tpfix'
echo "Reinicia para que se aplique. Luego, para confirmar que el kernel la cargo:"
echo '  dmesg | grep -i "ACPI OVERRIDE\|table found in initrd"'
echo '  grep -i elan /proc/bus/input/devices   # (o el nombre de tu touchpad)'
