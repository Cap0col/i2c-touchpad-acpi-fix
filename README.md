<p align="center">
  <img src="banner.svg" alt="Antes: BIOS sin FMCN, SDA_HOLD minimo, EREMOTEIO. Despues: SSDT con FMCN inyectada en el initrd, touchpad funcionando" width="100%">
</p>

# Arreglo de raíz para touchpads I2C que fallan al arrancar (AMD/Intel + DesignWare)

Esto no es un parche para un touchpad concreto: es un **método** para
encontrar y corregir la causa real cuando un periférico por I2C (touchpad,
táctil, lo que sea) falla de forma **consistente** al arrancar en frío, con
un mensaje como:

    i2c_hid_acpi i2c-XXXXYYYY:00: failed to fetch HID descriptor: -121

`-121` es `EREMOTEIO`: el chip no contesta. Si reintentar más veces (así
subas el número de reintentos a cientos o miles) no lo arregla pase lo que
pase, **no es un problema de timing al azar**: es que el controlador I2C
arranca con una configuración que ese chip en concreto no tolera, y nada
se la corrige solo.

Validado en un HP Pavilion 15-ec1xxx (AMD Ryzen + touchpad ELAN0718) en
Kali Linux, pero el método no depende de esa laptop en particular.

## Por qué pasa

En la mayoría de portátiles AMD recientes (y en muchos Intel), el
controlador I2C es un **Synopsys DesignWare** (`AMDI0010` en AMD,
`INT34xx`/`80860Fxx` en Intel). Linux
(`drivers/i2c/busses/i2c-designware-common.c`, función
`i2c_dw_acpi_configure()`) busca en la ACPI de ese controlador cuatro
métodos opcionales — `SSCN`, `FMCN`, `FPCN`, `HSCN`, uno por velocidad de
bus — que deben devolver un `Package` de 3 enteros: `HCNT`, `LCNT` y
`SDA_HOLD` (tiempo de "hold" de la línea SDA; 16 bits para TX, 16 bits
para RX, empacados en un entero de 32 bits: `(RX << 16) | TX`).

Si tu BIOS **no define** ese método para la velocidad que usa tu touchpad
(normalmente `FMCN`, 400 kHz), Linux simplemente conserva lo que haya en
el registro de hardware al arrancar — y en frío, muchas placas dejan ahí
un valor mínimo (a veces el `SDA_HOLD` queda en 0, y el propio kernel solo
le pone 1 ciclo "por si acaso"). Para touchpads más exigentes, 1 ciclo no
alcanza: el chip no tiene tiempo de leer la línea y nunca contesta. No es
que el touchpad esté roto ni que el driver tenga un bug: es que falta un
dato que la BIOS debería dar y no da.

**La prueba de que es esto y no otra cosa:** arrancar por el menú de la
BIOS, o suspender y despertar la máquina, suele hacer que el touchpad
funcione — porque esos caminos vuelven a programar el controlador I2C con
otros valores (la BIOS, al pasar por su propio código de inicialización,
o el kernel al reanudar desde suspensión). El arranque "en frío" normal de
Linux es el único que se queda con el valor por defecto insuficiente.

## Cómo confirmar que tu caso es este

1. `dmesg | grep -i "failed to fetch HID descriptor\|EREMOTEIO"` — el
   error debe aparecer siempre, no "a veces sí, a veces no" tras reintentar
   mucho (si fuera puramente intermitente, un parche de reintentos ya lo
   arreglaría — y en ese caso este método no es lo que necesitas).
2. Encuentra el controlador I2C de tu touchpad:

       cat /sys/bus/acpi/devices/TU-CHIP:00/status   # deberia ser 0x0F (presente y activo)
       readlink -f /sys/bus/acpi/devices/TU-CHIP:00/physical_node
       # algo como: /sys/devices/platform/AMDI0010:03/i2c-0/i2c-TU-CHIP:00

   El número tras `AMDI0010:` (aquí `03`) identifica cuál de los
   controladores DesignWare es.

3. Descompila tu DSDT y ubica el `Device` de ese controlador:

       sudo cat /sys/firmware/acpi/tables/DSDT > /tmp/dsdt.aml
       iasl -d /tmp/dsdt.aml        # genera dsdt.dsl
       grep -n "AMDI0010\|_HID" dsdt.dsl | less

   Busca el nombre ACPI corto (4 letras, p. ej. `I2CD`, `I2C3`...) bajo el
   que está declarado — en el HP de referencia es `\_SB.I2CD`. Dentro de
   ese `Device`, confirma que **no** hay ya un `Method (FMCN, ...)` (si ya
   existe, tu problema es otro).

## El arreglo: una SSDT que define el método que falta

**Usa primero [`diagnosticar.sh`](diagnosticar.sh)** en vez de hacer el
paso 2-3 de arriba a mano:

    sudo bash diagnosticar.sh NOMBRE-DE-TU-CHIP   # p.ej. ELAN0718, SYNA30B2...
    # o, si no sabes el nombre, sin argumentos: lista todos los controladores
    # I2C DesignWare del equipo y sus dispositivos, y te deja elegir.

Es de solo lectura (no toca nada del sistema): detecta el controlador I2C
correcto leyendo `/sys/bus/acpi/devices/*/path` (sin tener que descompilar
la DSDT a mano) y te deja un `mi-tpfix.dsl` ya compilado en
`mi-tpfix.aml`, con el `Scope` correcto para tu equipo. **Revísalo igual**
— los valores de `HCNT`/`LCNT` que pone son de referencia (típicos de
400 kHz en DesignWare), y el `SDA_HOLD` es un punto de partida para subir
si hace falta, no un número mágico garantizado para tu chip. Luego
instala con `sudo bash instalar.sh mi-tpfix.aml`.

Si prefieres hacerlo a mano (o `diagnosticar.sh` no encuentra tu
controlador porque usa otro tipo de chip I2C), [`tpfix.dsl`](tpfix.dsl) es
la plantilla de referencia (para un HP Pavilion 15-ec1xxx, `\_SB.I2CD`).
Copia el archivo, cambia el `Scope` al nombre que encontraste en tu DSDT,
y ajusta los valores:

```c
DefinitionBlock ("", "SSDT", 2, "CLAUDE", "TPFIX", 0x00000001)
{
    External (\_SB.I2CD, DeviceObj)        // <- tu Device aqui

    Scope (\_SB.I2CD)                       // <- y aqui
    {
        Method (FMCN, 0, NotSerialized)
        {
            Return (Package (0x03)
            {
                0x84,        // HCNT - cuenta alta del reloj SCL en modo Fast (400kHz)
                0xEF,        // LCNT - cuenta baja del reloj SCL en modo Fast
                0x00100010   // SDA_HOLD: RX<<16 | TX = 0x10 ciclos cada uno
            })
        }
    }
}
```

- **HCNT/LCNT**: déjalos en el valor que ya trae tu controlador (léelo con
  `i2c_dw_read_scl_reg`/depurando, o toma el mismo HCNT/LCNT que uses en
  otro equipo con el mismo SoC; en general no son la causa del fallo, solo
  hace falta devolverlos porque el método tiene que entregar los 3 a la
  vez). `0x84`/`0xEF` son los valores típicos de AMD Renoir/Cezanne a
  400 kHz; si tu equipo mide distinto, ajústalos.
- **SDA_HOLD**: esta es la parte que de verdad importa. Empieza con
  `0x00100010` (16 ciclos TX, 16 ciclos RX) y sube si tu chip sigue sin
  contestar; sube poco a poco, valores muy altos degradan la velocidad del
  bus.
- Si tu touchpad usa otra velocidad de bus, cambia `FMCN` por `SSCN`
  (100 kHz), `FPCN` (1 MHz) o `HSCN` (3.4 MHz) — mira qué frecuencia
  reporta `i2c_designware` para tu bus.

Compílalo:

    iasl tpfix.dsl        # genera tpfix.aml

Si compila sin errores, ya puedes instalar.

## El problema no obvio: cómo *cargar* la tabla (esto es lo que de verdad cuesta encontrar)

El kernel soporta instalar tablas ACPI extra desde el initrd
(`CONFIG_ACPI_TABLE_UPGRADE`, casi siempre activo). La [documentación
oficial](https://www.kernel.org/doc/html/latest/admin-guide/acpi/initrd_table_override.html)
dice que hay que meter el archivo en `kernel/firmware/acpi/` dentro del
initrd — y la mayoría de guías se quedan ahí, como si bastara con un hook
normal de `update-initramfs`/`mkinitcpio`. **No basta**, y por eso un
arreglo así a veces "se instala" pero no hace nada, sin ningún error en
el log:

El código que busca la tabla
(`drivers/acpi/tables.c:acpi_table_upgrade()`) usa `find_cpio_data()`, una
función de bajísimo nivel que **lee el cpio byte a byte, sin
descomprimir absolutamente nada**. Un initrd normal (initramfs-tools,
mkinitcpio, dracut...) es un único archivo cpio **comprimido** de
principio a fin. Si metes tu archivo dentro de ese mismo cpio con un hook
normal, cuando el kernel intente parsearlo seguirá viendo bytes
comprimidos donde espera una cabecera de cpio: no encuentra nada, y como
no es un "error", `acpi_table_upgrade()` simplemente no imprime nada y
sigue arrancando con la tabla original. Así de silencioso es el fallo.

La solución real: construir un **segundo cpio, sin comprimir, con solo tu
tabla**, y concatenarlo **antes** del initrd normal (que sí puede ir
comprimido). El kernel sabe leer varios cpios pegados uno tras otro — así
es como el propio Debian/Ubuntu ya mete el microcódigo de la CPU al
principio del initrd, por ejemplo.

### Cómo instalarlo según tu sistema

**Debian / Kali / Ubuntu (initramfs-tools):** usa [`instalar.sh`](instalar.sh)
de este repo. No mete el archivo con un hook normal: genera el cpio sin
comprimir aparte y lo antepone en `/etc/initramfs/post-update.d/`, que es
el punto de extensión que corre *después* de que `update-initramfs` ya
comprimió el initrd (ver `man update-initramfs` y los scripts de ejemplo
en `/usr/share/initramfs-tools/`).

**Arch / CachyOS (mkinitcpio) u otro bootloader:** el principio es el
mismo, pero la forma más simple y que no se pierde al regenerar el initrd
es dejar que el propio **bootloader** concatene dos imágenes en vez de
tocar el initrd:

- *GRUB*: la directiva `initrd` acepta varios archivos; cualquiera que
  escribas antes del initrd normal se concatena delante, tal cual
  necesitamos:

      initrd /boot/acpi-tpfix.cpio /boot/initramfs-linux.img

  (edita la entrada en `/boot/grub/grub.cfg` o, mejor, un script en
  `/etc/grub.d/` que lo añada solo, para que sobreviva a
  `grub-mkconfig`).
- *Limine*: en `limine.conf`, añade un segundo `MODULE_PATH` apuntando al
  cpio sin comprimir; Limine concatena los módulos del kernel en el orden
  en que aparecen.
- *systemd-boot / UKI*: hace falta reconstruir la UKI con ambos cpios ya
  concatenados (no hay forma de pasar dos `initrd=` separados), o usar el
  parámetro de arranque `initrd=` repetido si tu firmware UEFI lo soporta.

El cpio sin comprimir se genera igual en cualquier distro:

    mkdir -p build/kernel/firmware/acpi
    cp tpfix.aml build/kernel/firmware/acpi/
    (cd build && find kernel | cpio -o -H newc --quiet) > /boot/acpi-tpfix.cpio

## Verificar que de verdad cargó

Después de reiniciar:

    dmesg | grep -i "ACPI OVERRIDE\|table found in initrd"
    # deberia salir algo como:
    # ACPI: SSDT ACPI table found in initrd [kernel/firmware/acpi/tpfix.aml][0x54]

    # y tu tabla debe listarse entre las cargadas, con tu OEMID:
    for f in /sys/firmware/acpi/tables/SSDT*; do
      dd if="$f" bs=1 skip=10 count=14 2>/dev/null; echo "  <- $f"
    done

    # y, lo que importa, el touchpad debe aparecer solo, sin ningun script:
    cat /proc/bus/input/devices | grep -i -A8 nombre-de-tu-chip

Si no aparece ningún mensaje de `ACPI OVERRIDE`, el initrd sigue sin tener
el cpio sin comprimir al principio — revisa
`head -c 4096 /boot/tu-initrd | strings | grep tpfix`: el nombre del
archivo debe verse en texto plano cerca del byte 0, no enterrado más
adentro ni ausente.

## Por qué esto es mejor que un parche de reintentos

Un parche que solo aumenta los reintentos del driver `i2c-hid` sigue
siendo útil si tu touchpad falla de forma *intermitente* de verdad (el
chip a veces contesta rápido, a veces tarda). Pero si falla siempre igual,
reintentar 200 o 5000 veces no cambia nada — se confirmó empíricamente en
el hardware de referencia: con el driver parcheado y 5000 reintentos
seguía dando `-121` exactamente igual. La diferencia es que aquello es una
capa de software que *rodea* el síntoma; esto corrige el dato real que el
chip necesita, así que funciona con el driver **original** del kernel, sin
compilar nada, sin DKMS, y además arregla el bus I2C para cualquier otro
periférico que comparta el mismo controlador.

## Desinstalar

    sudo bash desinstalar.sh

## Licencia

MIT — ver [`LICENSE`](LICENSE). El fragmento de
`i2c-designware-common.c` citado en este README es del kernel Linux
(GPL-2.0, solo citado con fines explicativos); `tpfix.dsl`/`tpfix.aml`/los
scripts son trabajo original, sin relación con ningún código del kernel.
