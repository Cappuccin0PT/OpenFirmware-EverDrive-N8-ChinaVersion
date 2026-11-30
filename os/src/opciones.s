; opciones.s — pantalla de opciones del menú (Select+Start). GPL-3.0-or-later, código propio.
;
; Cinco opciones; ▲ o ▼ eligen una (la elegida, en rojo; da la vuelta) y ◀ ▶ la cambian:
;  - Volumen del cartucho: el volumen del sonido de expansión (FDS, VRC6, VRC7, 5B, N163, MMC5; solo llega a la
;    consola en la Famicom). El paso va de -4 a +4 (vol_reg 0-8; el 0 = 4 = el volumen calibrado de cada chip, ver
;    hdl/rtl/n8_top.v). El lanzador lo escribe en el reg 137 del FPGA (docs/sonido-volumen.md).
;  - Diagnóstico: Sí o No (de fábrica, No). Con Sí, el menú enseña el arranque, los contadores, la tarjeta y el mando
;    en vivo (principal.s: pintar_fijos); sin él, esas filas quedan vacías y la lista tiene más sitio.
;  - Colores: Clásico, Azul, Verde o Ámbar (da la vuelta). Se ve al momento: al cambiarlo se escriben en la paleta de la
;    PPU sus tres colores (fondo, texto, elegido; principal.s: temas), y al arrancar los sube `paleta`.
;  - Último juego al encender: Sí o No (de fábrica, Sí). Con No, el arranque en frío abre la raíz con el cursor arriba.
;  - Controles: A o ▶ enseñan una página con los botones del menú y de los juegos; B, A o Start vuelven a la opción.
; B o Start vuelven a la lista y lo guardan en el banco 8 (PRG-RAM con pila, $6120: "N8OP", paso, suma $5A + paso,
; opciones, suma + $A5). Opciones (opc_bits): bit 0 = diagnóstico, bit 1 = 1 si NO se abre el último juego (así un N8OP
; con 0 da «Sí»), bits 2-3 = el tema de colores. opc_cargar (principal.s) lo lee al arrancar; si las opciones no cuadran
; (un N8OP de antes de que existieran), todo vuelve a fábrica y el volumen sigue valiendo.
;
; No cabe en la ROM del OS: el código va en el segmento FDSOVL, con el del FDS, en el banco 8 ($7000-$7FFF); los
; textos van en la ROM (RODATA, siempre visible en $8000-$D3FF). Se llama con el banco 8 en la ventana $6000
; (principal.s: opciones) y no cambia el reg 129 mientras corre. Ocupa las filas 3-27 de la pantalla: al salir, las
; rehace principal (pintar_fijos) y la lista vuelve a subir entera (subir_filas).
; Con la pantalla encendida solo escribe en la PPU justo tras esperar la NMI (VBlank), y solo lo que cambia (las
; etiquetas de la opción de antes y la nueva, o el valor que se toca): repintarlo todo no cabe en el VBlank. Las
; páginas enteras (al entrar, y al entrar y salir de Controles) se pintan con la pantalla apagada.

        .setcpu "6502"
        .include "os.inc"
        .include "version.inc"

        .export opc_pantalla
        .import compon_ayuda, vol_reg, opc_bits, ppu_dir, textos_fijos, espacio, sin_scroll, repetir, subir_filas, reencender
        .import firma_opc, pintar_fijos, temas
        .importzp ptr, nmis, botones, antes, nuevos, fila_sub, filas_pend, sel_ant

NT       = $2000
OPC      = $6120
OPCIONES = 6                    ; volumen, diagnóstico, colores, último juego, controles, acerca de
FILA_ENC = NT + 4 * 32 + 1      ; el título (la cabecera de la lista)
FILA_VOL = NT + 7 * 32 + 3      ; el paso del volumen
FILA_DV  = NT + 12 * 32 + 3     ; el diagnóstico: Sí / No
FILA_COL = NT + 16 * 32 + 3     ; el tema de colores
FILA_UL  = NT + 19 * 32 + 3     ; el último juego: Sí / No

.macro en dir
        lda     #>(dir)
        ldx     #<(dir)
        jsr     ppu_dir
.endmacro

.macro texto dir, cad
        .byte   >(dir), <(dir)
        .byte   cad, 0
.endmacro

        .segment "FDSBSS"
opc_sel:    .res 1              ; opción elegida: 0 = volumen, 1 = diagnóstico, 2 = colores, 3 = último juego, 4 = controles, 5 = acerca de
opc_ant:    .res 1              ; la elegida antes de este fotograma
opc_msk:    .res 1              ; XOR de las etiquetas que se escriben ($80 = rojo)
opc_i:      .res 1

        .segment "FDSOVL"

opc_pantalla:
        lda     #0
        sta     opc_sel
@dibuja:                                ; (también al volver de Controles, con la misma opción elegida)
        lda     #0
        sta     PPUMASK
        jsr     limpiar
        lda     #<textos_opc
        sta     ptr
        lda     #>textos_opc
        sta     ptr+1
        jsr     textos_fijos
        ldx     #OPCIONES - 1
@e:     stx     opc_i
        jsr     opc_etq
        ldx     opc_i
        dex
        bpl     @e
        jsr     opc_valor
        jsr     opc_diag
        jsr     opc_color
        jsr     opc_ult
        jsr     encender                ; (Select+Start, todavía pulsados, no cuentan)
@bucle: jsr     espera_pad
        jsr     repetir                 ; mantener ◀ o ▶ repite
        lda     nuevos
        and     #%01010000              ; B o Start: volver
        beq     :+
        jmp     @salir
:
        lda     opc_sel
        sta     opc_ant
        cmp     #4                      ; Controles y Acerca de: A o ▶ abren su página
        bcc     @mover
        lda     nuevos
        and     #%10000001
        bne     @ctl
@mover: lda     nuevos
        and     #%00000100              ; abajo: la siguiente (de la última, la primera)
        beq     :+
        ldx     opc_sel
        inx
        cpx     #OPCIONES
        bcc     @a
        ldx     #0
@a:     stx     opc_sel
:       lda     nuevos
        and     #%00001000              ; arriba: la anterior
        beq     :+
        ldx     opc_sel
        dex
        bpl     @b
        ldx     #OPCIONES - 1
@b:     stx     opc_sel
:       lda     opc_sel                 ; la elección ha cambiado: se repintan solo las dos etiquetas
        cmp     opc_ant
        beq     :+
        ldx     opc_ant
        jsr     opc_etq
        ldx     opc_sel
        jsr     opc_etq
:       lda     nuevos
        and     #%00000011              ; ◀ o ▶: cambia el valor de la opción elegida y se repinta solo ese
        beq     @sin
        jsr     opc_cambia
        jsr     opc_valor_sel
@sin:   lda     nuevos
        beq     @bucle
        jsr     sin_scroll              ; (algo se ha escrito en la PPU)
        jmp     @bucle
@ctl:   lda     #0
        sta     PPUMASK
        jsr     limpiar
        ldx     opc_sel
        lda     pag_lo-4,x
        sta     ptr
        lda     pag_hi-4,x
        sta     ptr+1
        jsr     textos_fijos
        jsr     encender
@cw:    jsr     espera_pad              ; B, A o Start: otra vez las opciones
        lda     nuevos
        and     #%11010000
        beq     @cw
        jmp     @dibuja
@salir: jsr     opc_guardar
        lda     #0
        sta     PPUMASK
        jsr     pintar_fijos            ; las filas 3, 5 y 27 según el diagnóstico
        jsr     compon_ayuda            ; la fila 27 también va por la cola (con la ayuda de un error, si la hay)
        lda     #0                      ; la lista otra vez: cabecera, las filas, la información y la fila 27
        sta     fila_sub
        ldx     #FILAS + 3
        stx     filas_pend
        jsr     subir_filas
        lda     #$FF                    ; el cursor se vuelve a pintar
        sta     sel_ant
        jmp     reencender

; Una pulsación nueva (sin repetir) cada fotograma: espera la NMI y deja en `nuevos` lo que se ha pulsado desde antes.
espera_pad:
        lda     nmis
@vb:    cmp     nmis
        beq     @vb
        lda     antes
        eor     #$FF
        and     botones
        sta     nuevos
        lda     botones
        sta     antes
        rts

; Enciende la pantalla (pintada con ella apagada) en un VBlank; lo que esté pulsado ahora no cuenta.
encender:
        lda     #$FF
        sta     antes
        lda     nmis
@vb:    cmp     nmis
        beq     @vb
        jsr     sin_scroll
        lda     #%00001010
        sta     PPUMASK
        rts

; Filas 3-27 en blanco (con la pantalla apagada).
limpiar:
        en      NT + 3 * 32
        ldx     #25
@f:     ldy     #32
@c:     jsr     espacio
        dey
        bne     @c
        dex
        bne     @f
        rts

; La etiqueta de la opción X (en rojo si es la elegida): su registro es dirección PPU y texto, como textos_fijos.
opc_etq:
        lda     etq_lo,x
        sta     ptr
        lda     etq_hi,x
        sta     ptr+1
        lda     #0
        cpx     opc_sel
        bne     :+
        lda     #$80
:       sta     opc_msk
        ldy     #0
        lda     (ptr),y
        pha
        iny
        lda     (ptr),y
        tax
        pla
        jsr     ppu_dir
        iny
@c:     lda     (ptr),y
        beq     @f
        eor     opc_msk
        sta     PPUDATA
        iny
        bne     @c
@f:     rts

; ◀ (bit 1 de nuevos) o ▶ (bit 0) sobre la opción elegida.
opc_cambia:
        lda     opc_sel
        beq     @vol
        cmp     #2
        bcc     @diag
        beq     @col
        cmp     #3
        beq     @ult
        rts
@vol:   lda     nuevos
        lsr
        bcc     @vi
        lda     vol_reg                 ; ▶ sube (tope en +4)
        cmp     #8
        bcs     @vi
        inc     vol_reg
@vi:    lda     nuevos
        and     #%00000010              ; ◀ baja (tope en -4)
        beq     @fin
        lda     vol_reg
        beq     @fin
        dec     vol_reg
@fin:   rts
@diag:  lda     nuevos                  ; ▶ = Sí (bit 0 a 1), ◀ = No
        lsr
        lda     opc_bits
        bcc     @dn
        ora     #%0001
        bne     @st
@dn:    and     #%1110
@st:    sta     opc_bits
        rts
@ult:   lda     nuevos                  ; ▶ = Sí (bit 1 a 0), ◀ = No (bit 1 a 1)
        lsr
        lda     opc_bits
        bcc     @un
        and     #%1101
        jmp     @st
@un:    ora     #%0010
        bne     @st
@col:   lda     nuevos                  ; el tema (bits 2-3) da la vuelta: ▶ el siguiente, ◀ el anterior
        lsr
        lda     opc_bits
        bcc     @ci
        clc
        adc     #4
        jmp     @cm
@ci:    sec
        sbc     #4
@cm:    and     #%1111
        jmp     @st

; El valor de la opción elegida.
opc_valor_sel:
        lda     opc_sel
        bne     :+
        jmp     opc_valor
:       cmp     #2
        bcc     opc_diag
        beq     opc_color
        cmp     #3
        beq     opc_ult
        rts

; El diagnóstico y el último juego, «◀ No ▶» o «◀ Sí ▶» (de ancho fijo).
opc_diag:
        en      FILA_DV
        lda     opc_bits
        and     #1
        jmp     si_no
opc_ult:
        en      FILA_UL
        lda     opc_bits
        and     #2                      ; (bit 1 a 1 = No)
        eor     #2
si_no:  pha
        lda     #C_IZQ
        sta     PPUDATA
        jsr     espacio
        pla
        beq     @no
        lda     #'S'
        sta     PPUDATA
        lda     #C_i
        bne     @r
@no:    lda     #'N'
        sta     PPUDATA
        lda     #'o'
@r:     sta     PPUDATA
        jsr     espacio
        lda     #C_CURSOR
        sta     PPUDATA
        rts

; El tema: «◀ Clásico ▶» (nombres de 7 letras) y sus tres colores en la paleta de la PPU (la vista previa).
opc_color:
        en      FILA_COL
        lda     #C_IZQ
        sta     PPUDATA
        jsr     espacio
        lda     opc_bits
        and     #%1100
        asl                             ; 8 bytes por nombre
        tax
        ldy     #7
@n:     lda     nombres_tema,x
        sta     PPUDATA
        inx
        dey
        bne     @n
        jsr     espacio
        lda     #C_CURSOR
        sta     PPUDATA
        en      $3F00
        lda     opc_bits
        and     #%1100
        tax
        lda     temas,x
        sta     PPUDATA
        lda     temas+1,x
        sta     PPUDATA
        lda     temas+2,x
        sta     PPUDATA
        rts

; El paso en pantalla: «◀ -2 ▶  ===------» (signo, cifra y una barra de 9).
opc_valor:
        en      FILA_VOL
        lda     #C_IZQ
        sta     PPUDATA
        jsr     espacio
        ldx     #'+'
        lda     vol_reg
        sec
        sbc     #4
        bcs     @pos
        eor     #$FF                    ; negativo: el valor absoluto (acarreo = 0: +1)
        adc     #1
        ldx     #'-'
@pos:   bne     @sig
        ldx     #' '                    ; el 0, sin signo
@sig:   stx     PPUDATA
        ora     #'0'
        sta     PPUDATA
        jsr     espacio
        lda     #C_CURSOR
        sta     PPUDATA
        jsr     espacio
        jsr     espacio
        ldx     #0
@b:     lda     #C_BLOQUE
        cpx     vol_reg
        bcc     @p
        beq     @p
        lda     #'-'
@p:     sta     PPUDATA
        inx
        cpx     #9
        bne     @b
        rts

opc_guardar:
        ldx     #3
@f:     lda     firma_opc,x
        sta     OPC,x
        dex
        bpl     @f
        lda     vol_reg
        sta     OPC+4
        clc
        adc     #$5A
        sta     OPC+5
        lda     opc_bits
        and     #%1111
        sta     OPC+6
        clc
        adc     #$A5
        sta     OPC+7
        rts

; ------------------------------------------------------------------------------------------------ textos (en la ROM)
        .segment "RODATA"

etq_lo:     .byte   <e_vol, <e_diag, <e_col, <e_ult, <e_ctl, <e_acd
etq_hi:     .byte   >e_vol, >e_diag, >e_col, >e_ult, >e_ctl, >e_acd
e_vol:      texto   NT + 6 * 32 + 1,  "Volumen del cartucho"
e_diag:     texto   NT + 11 * 32 + 1, {"Diagn", C_o, "stico"}
e_col:      texto   NT + 15 * 32 + 1, "Colores"
e_ult:      texto   NT + 18 * 32 + 1, {C_U, "ltimo juego al encender"}
e_ctl:      texto   NT + 22 * 32 + 1, "Controles"
e_acd:      texto   NT + 23 * 32 + 1, "Acerca de"
pag_lo:     .byte   <textos_ctl, <textos_acd
pag_hi:     .byte   >textos_ctl, >textos_acd

; Nombres de los temas, 7 letras + 1 de relleno, en el orden de `temas` (principal.s)
nombres_tema:
        .byte   "Cl", C_a, "sico", 0
        .byte   "Azul   ", 0
        .byte   "Verde  ", 0
        .byte   C_A, "mbar  ", 0

textos_opc:
        texto   FILA_ENC,               "Opciones"
        texto   FILA_VOL + 32,          "0 = calibrado. Solo Famicom:"
        texto   FILA_VOL + 2 * 32,      "FDS VRC6 VRC7 5B N163 MMC5"
        texto   FILA_DV + 32,           "Arranque, tarjeta y mando"
        texto   FILA_UL + 32,           {"Abre su carpeta y lo elige"}
        texto   NT + 24 * 32 + 3,       {"A o ", C_CURSOR, " abre la p", C_a, "gina"}
        texto   NT + 26 * 32 + 1,       "Arriba/abajo: elegir"
        texto   NT + 27 * 32 + 1,       {C_IZQ, C_CURSOR, " cambiar  A ver  B volver"}
        .byte   $FF

textos_ctl:
        texto   FILA_ENC,               "Controles"
        texto   NT + 6 * 32 + 1,        "En la lista"
        texto   NT + 7 * 32 + 2,        "A o Start  abrir o lanzar"
        texto   NT + 8 * 32 + 2,        "B          carpeta de arriba"
        texto   NT + 9 * 32 + 2,        {"Arriba/abajo  mover (mant", C_e, "n)"}
        texto   NT + 10 * 32 + 2,       {C_IZQ, C_CURSOR, "         cambiar de p", C_a, "gina"}
        texto   NT + 11 * 32 + 2,       {"Select+", C_IZQ, C_CURSOR, "  saltar por letra"}
        texto   NT + 12 * 32 + 2,       {"Select+Start  opciones"}
        texto   NT + 14 * 32 + 1,       "En un juego"
        texto   NT + 15 * 32 + 2,       {"RESET  vuelve al men", C_u}
        texto   NT + 16 * 32 + 2,       "Kit Lava: Select 2,5 s y"
        texto   NT + 17 * 32 + 2,       "luego Select+A 5 s"
        texto   NT + 18 * 32 + 2,       "FDS: B+Select cambia de cara"
        texto   NT + 27 * 32 + 1,       "A, B o Start: volver"
        .byte   $FF

textos_acd:
        texto   FILA_ENC,               "Acerca de"
        texto   NT + 6 * 32 + 1,        {"OpenFirmware N8 v", VERSION_OS}
        texto   NT + 7 * 32 + 1,        "Firmware libre para el"
        texto   NT + 8 * 32 + 1,        "EverDrive N8 (clon chino)"
        texto   NT + 10 * 32 + 1,       "Desarrollador:"
        texto   NT + 11 * 32 + 2,       "Luisk Aycardi"
        texto   NT + 12 * 32 + 1,       "Licencia: GPL-3.0-or-later"
        texto   NT + 14 * 32 + 1,       {"C", C_o, "digo fuente:"}
        texto   NT + 15 * 32 + 2,       "github.com/LuiskAycardi/"
        texto   NT + 16 * 32 + 2,       "OpenFirmware-EverDrive-N8-"
        texto   NT + 17 * 32 + 2,       "ChinaVersion"
        texto   NT + 19 * 32 + 1,       "Apoya el proyecto:"
        texto   NT + 20 * 32 + 2,       "ko-fi.com/luiskaycardi"
        texto   NT + 27 * 32 + 1,       "A, B o Start: volver"
        .byte   $FF
