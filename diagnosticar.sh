#!/usr/bin/env bash
# Asistente guiado: detecta EN TU EQUIPO cual es el controlador I2C que
# alimenta tu touchpad (o cualquier otro chip I2C que falle igual al
# arrancar) y te genera un tpfix.dsl ya rellenado con la ruta ACPI
# correcta, listo para revisar y compilar.
#
# Solo LEE informacion del sistema (ACPI/sysfs). No escribe nada en el
# hardware ni instala nada por si solo: el resultado es un archivo .dsl
# que tu revisas antes de compilarlo e instalarlo con instalar.sh.
#
# Uso:
#   sudo bash diagnosticar.sh                # lista todo y pregunta
#   sudo bash diagnosticar.sh ELAN0718       # busca directo ese chip
set -euo pipefail
[[ $EUID -eq 0 ]] || exec sudo bash "$0" "$@"

dir=$(dirname "$(readlink -f "$0")")
buscar="${1:-}"

drv=/sys/bus/platform/drivers/i2c_designware
if [[ ! -d "$drv" ]]; then
  echo "No encuentro el driver i2c_designware cargado/enlazado en este equipo."
  echo "Este metodo es para controladores I2C 'Synopsys DesignWare' (comunes"
  echo "en AMD con ACPI AMDI0010* e Intel con ACPI INT34* / 80860Fxx)."
  echo "Si tu touchpad usa otro tipo de controlador I2C, el README explica"
  echo "el principio general, pero este asistente no puede autocompletarlo."
  exit 1
fi

mapfile -t controladores < <(find "$drv" -maxdepth 1 -mindepth 1 -type l -printf "%f\n" 2>/dev/null | grep -v "^module$")
if [[ ${#controladores[@]} -eq 0 ]]; then
  echo "No hay controladores i2c_designware enlazados ahora mismo."
  exit 1
fi

echo "=== Controladores I2C DesignWare en este equipo ==="
declare -A scope_de
for c in "${controladores[@]}"; do
  scope=""
  if [[ -r "/sys/bus/acpi/devices/$c/path" ]]; then
    scope=$(cat "/sys/bus/acpi/devices/$c/path" 2>/dev/null || true)
  fi
  scope_de["$c"]="$scope"
  clientes=$(find -L "$drv/$c" -maxdepth 2 -iname "i2c-*:*" -printf "%f " 2>/dev/null || true)
  echo "- $c  (ruta ACPI: ${scope:-?})"
  [[ -n "$clientes" ]] && echo "    dispositivos en su bus: $clientes"
done
echo

elegido=""
if [[ -n "$buscar" ]]; then
  for c in "${controladores[@]}"; do
    hallado=$(find -L "$drv/$c" -maxdepth 2 -iname "*${buscar}*" 2>/dev/null || true)
    if [[ -n "$hallado" ]]; then
      elegido="$c"
      break
    fi
  done
  if [[ -z "$elegido" ]]; then
    echo "No encontre ningun controlador cuyo bus tenga un dispositivo que"
    echo "coincida con '$buscar'. Revisa la lista de arriba y elige a mano."
  fi
fi

if [[ -z "$elegido" ]]; then
  if [[ ${#controladores[@]} -eq 1 ]]; then
    elegido="${controladores[0]}"
    echo "Solo hay uno: uso $elegido."
  else
    read -rp "Escribe el nombre del controlador correcto (de la lista de arriba): " elegido
  fi
fi

scope="${scope_de[$elegido]:-}"
if [[ -z "$scope" ]]; then
  echo "No pude leer la ruta ACPI de $elegido automaticamente."
  echo "Buscala a mano: sudo cat /sys/firmware/acpi/tables/DSDT > /tmp/dsdt.aml && iasl -d /tmp/dsdt.aml"
  exit 1
fi

echo
echo "Controlador elegido: $elegido"
echo "Ruta ACPI (Scope): $scope"
echo

salida="$dir/mi-tpfix.dsl"
cat > "$salida" <<EOF
DefinitionBlock ("", "SSDT", 2, "CLAUDE", "TPFIX", 0x00000001)
{
    External (${scope#\\}, DeviceObj)

    Scope (${scope#\\})
    {
        /*
         * Generado por diagnosticar.sh para $elegido en este equipo.
         *
         * HCNT/LCNT: valores tipicos de referencia para 400kHz (modo
         * Fast) en controladores DesignWare de AMD/Intel. CONFIRMALOS
         * o ajustalos para tu equipo si tu bus corre a otra velocidad
         * o si el touchpad sigue sin responder con estos.
         *
         * SDA_HOLD: aqui esta la causa real en la mayoria de los casos.
         * Empieza en 0x00100010 (16 ciclos TX, 16 RX) y sube poco a poco
         * si hace falta (p.ej. 0x00200020). No lo subas mas de lo
         * necesario: valores muy altos degradan la velocidad del bus.
         */
        Method (FMCN, 0, NotSerialized)
        {
            Return (Package (0x03)
            {
                0x84,        // HCNT - confirma/ajusta para tu equipo
                0xEF,        // LCNT - confirma/ajusta para tu equipo
                0x00100010   // SDA_HOLD: RX<<16 | TX
            })
        }
    }
}
EOF

echo "Generado: $salida"
echo

if command -v iasl >/dev/null 2>&1; then
  if iasl "$salida" 2>&1 | tail -15; then
    echo
    echo "Compilo bien: $dir/mi-tpfix.aml"
  else
    echo
    echo "No compilo. Revisa el Scope (quiza tu equipo ya tiene un Device"
    echo "distinto ahi, o el nombre $scope no es valido tal cual)."
    exit 1
  fi
else
  echo "iasl no esta instalado. Instala 'acpica-tools' (Debian/Kali/Ubuntu)"
  echo "o 'acpica' (Arch) y corre: iasl $salida"
fi

echo
echo "Siguiente paso:"
echo "  1. Abre $salida y revisa que el Scope y los valores tengan sentido."
echo "  2. Si lo cambias, recompila con: iasl $salida"
echo "  3. Copialo como tpfix.dsl/tpfix.aml de esta carpeta, o apunta"
echo "     instalar.sh a mi-tpfix.aml, y corre: sudo bash instalar.sh"
echo "  4. Reinicia y verifica con dmesg (ver README.md, seccion 'Verificar')."
