; opciones.s — pantalla de opciones del menú (Select+Start). GPL-3.0-or-later, código propio.
;
; Dos opciones; ▲ o ▼ eligen una (la elegida, en rojo) y ◀ ▶ la cambian:
;  - Volumen del cartucho: el volumen del sonido de expansión (FDS, VRC6, VRC7, 5B, N163, MMC5; solo llega a la
;    consola en la Famicom). El paso va de -4 a +4 (vol_reg 0-8; el 0 = 4 = el volumen calibrado de cada chip, ver
;    hdl/rtl/n8_top.v). El lanzador lo escribe en el reg 137 del FPGA (docs/sonido-volumen.md).
;  - Diagnóstico: Sí o No (de fábrica, No). Con Sí, el menú enseña el arranque, los contadores, la tarjeta y el mando
;    en vivo (principal.s: pintar_fijos); sin él, esas filas quedan vacías y la lista tiene más sitio.
; B o Start vuelven a la lista y lo guardan en el banco 8 (PRG-RAM con pila, $6120: "N8OP", paso, suma $5A + paso,
; opciones, suma + $A5). opc_cargar (principal.s) lo lee al arrancar; si las opciones no cuadran (un N8OP de antes de
; que existieran), el diagnóstico queda apagado y el volumen sigue valiendo.
;
; No cabe en la ROM del OS: va en el segmento FDSOVL, con el código del FDS, en el banco 8 ($7000-$7FFF). Se llama
; con el banco 8 en la ventana $6000 (principal.s: opciones) y no cambia el reg 129 mientras corre. Ocupa las filas
; 3-27 de la pantalla: al salir, las rehace principal (pintar_fijos) y la lista vuelve a subir entera (subir_filas).
; Con la pantalla encendida solo escribe en la PPU justo tras esperar la NMI (VBlank).

        .setcpu "6502"
        .include "os.inc"

        .export opc_pantalla
        .import compon_ayuda, vol_reg, opc_bits, ppu_dir, textos_fijos, espacio, sin_scroll, repetir, subir_filas, reencender
        .import firma_opc, pintar_fijos
        .importzp ptr, nmis, botones, antes, nuevos, fila_sub, filas_pend, sel_ant

NT       = $2000
OPC      = $6120
FILA_ENC = NT + 4 * 32 + 1      ; el título (la cabecera de la lista)
FILA_E0  = NT + 8 * 32 + 1      ; etiqueta de cada opción
FILA_E1  = NT + 16 * 32 + 1
FILA_VOL = NT + 10 * 32 + 3     ; el paso del volumen
FILA_DV  = NT + 18 * 32 + 3     ; el diagnóstico: Sí / No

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
opc_sel:    .res 1              ; opción elegida: 0 = volumen, 1 = diagnóstico
opc_msk:    .res 1              ; XOR de las etiquetas que se escriben ($80 = rojo)
opc_i:      .res 1

        .segment "FDSOVL"

opc_pantalla:
        lda     #0
        sta     PPUMASK
        sta     opc_sel
        en      NT + 3 * 32             ; filas 3-27 en blanco
        ldx     #25
@f:     ldy     #32
@c:     jsr     espacio
        dey
        bne     @c
        dex
        bne     @f
        lda     #<textos_opc
        sta     ptr
        lda     #>textos_opc
        sta     ptr+1
        jsr     textos_fijos
        jsr     opc_pinta
        lda     #$FF                    ; Select+Start, todavía pulsados, no cuentan
        sta     antes
        lda     nmis
@vb:    cmp     nmis
        beq     @vb
        jsr     sin_scroll
        lda     #%00001010
        sta     PPUMASK
@bucle: lda     nmis
@vb2:   cmp     nmis
        beq     @vb2
        lda     antes
        eor     #$FF
        and     botones
        sta     nuevos
        lda     botones
        sta     antes
        jsr     repetir                 ; mantener ◀ o ▶ repite
        lda     nuevos
        and     #%00001100              ; arriba o abajo: la otra opción
        beq     :+
        lda     opc_sel
        eor     #1
        sta     opc_sel
:       lda     opc_sel
        bne     @diag
        lda     nuevos                  ; volumen: derecha sube, izquierda baja
        lsr
        bcc     @izq
        lda     vol_reg
        cmp     #8
        bcs     @izq
        inc     vol_reg
@izq:   lda     nuevos
        and     #%00000010
        beq     @pinta
        lda     vol_reg
        beq     @pinta
        dec     vol_reg
        jmp     @pinta
@diag:  lda     nuevos                  ; diagnóstico: derecha = Sí, izquierda = No
        lsr
        bcc     :+
        lda     #1
        sta     opc_bits
:       lda     nuevos
        and     #%00000010
        beq     @pinta
        lda     #0
        sta     opc_bits
@pinta: lda     nuevos
        beq     @sin
        jsr     opc_pinta               ; en el VBlank: las dos etiquetas y los dos valores (unos 1400 ciclos)
        jsr     sin_scroll
@sin:   lda     nuevos
        and     #%01010000              ; B o Start: volver
        beq     @bucle
        jsr     opc_guardar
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

; Etiquetas (la de la opción elegida, en rojo) y valores.
opc_pinta:
        ldx     #1
@o:     stx     opc_i
        lda     etq_txt_lo,x
        sta     ptr
        lda     etq_txt_hi,x
        sta     ptr+1
        lda     #0
        cpx     opc_sel
        bne     :+
        lda     #$80
:       sta     opc_msk
        lda     etq_hi,x
        pha
        lda     etq_lo,x
        tax
        pla
        jsr     ppu_dir
        ldy     #0
@c:     lda     (ptr),y
        beq     @f
        eor     opc_msk
        sta     PPUDATA
        iny
        bne     @c
@f:     ldx     opc_i
        dex
        bpl     @o
        jsr     opc_valor
; El diagnóstico en pantalla: «◀ No ▶» o «◀ Sí ▶».
opc_diag:
        en      FILA_DV
        lda     #C_IZQ
        sta     PPUDATA
        jsr     espacio
        lda     opc_bits
        and     #1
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
        and     #1
        sta     OPC+6
        clc
        adc     #$A5
        sta     OPC+7
        rts

etq_lo:     .byte   <FILA_E0, <FILA_E1
etq_hi:     .byte   >FILA_E0, >FILA_E1
etq_txt_lo: .byte   <t_vol, <t_diag
etq_txt_hi: .byte   >t_vol, >t_diag
t_vol:      .byte   "Volumen del cartucho", 0
t_diag:     .byte   "Diagn", C_o, "stico", 0

textos_opc:
        texto   FILA_ENC,               "Opciones"
        texto   FILA_VOL + 32 + 0,      "0 = calibrado (de -4 a +4)"
        texto   FILA_VOL + 3 * 32 - 2,  "Solo se oye en la Famicom:"
        texto   FILA_VOL + 4 * 32 - 2,  "FDS VRC6 VRC7 5B N163 MMC5"
        texto   FILA_DV + 32 - 2,       {"Arranque, tarjeta y mando"}
        texto   NT + 25 * 32 + 1,       "Arriba/abajo: elegir"
        texto   NT + 26 * 32 + 1,       {C_IZQ, C_CURSOR, " cambiar    B volver"}
        .byte   $FF
