DefinitionBlock ("", "SSDT", 2, "CLAUDE", "TPFIX", 0x00000001)
{
    External (\_SB.I2CD, DeviceObj)

    Scope (\_SB.I2CD)
    {
        /*
         * El controlador i2c-designware del kernel busca un metodo FMCN
         * (Fast Mode Configuration) en este controlador para fijar
         * HCNT/LCNT/SDA_HOLD. Esta tabla no lo define, asi que Linux
         * conserva lo que haya en el registro SDA_HOLD al arrancar (a
         * menudo 1 ciclo), demasiado corto para el touchpad ELAN0718.
         * Aqui fijamos HCNT/LCNT a los mismos valores que ya usa el
         * controlador en modo Fast (400kHz) y subimos el hold de SDA.
         */
        Method (FMCN, 0, NotSerialized)
        {
            Return (Package (0x03)
            {
                0x84,        // HCNT (sin cambios)
                0xEF,        // LCNT (sin cambios)
                0x00100010   // SDA_HOLD: TX=0x10 RX=0x10 (antes 1:1)
            })
        }
    }
}
