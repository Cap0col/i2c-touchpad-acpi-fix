#!/usr/bin/env bash
# Quita el arreglo ACPI y reconstruye el initrd original.
[[ $EUID -eq 0 ]] || exec sudo bash "$0" "$@"
set -e
rm -f /etc/initramfs/post-update.d/tpfix-acpi-prepend
rm -rf /usr/local/share/acpi-tpfix
update-initramfs -u -k all
echo "Quitado. Reinicia para que se aplique."
