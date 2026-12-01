; opciones.s — pantalla de opciones del menú (Select+Start). GPL-3.0-or-later, código propio.
;
; Siete opciones; ▲ o ▼ eligen una (la elegida, en rojo; da la vuelta) y ◀ ▶ la cambian:
;  - Idioma («Language / Idioma», igual en los tres): inglés, español o portugués de Brasil (de fábrica, inglés). Cargar
;    un idioma lee su bloque de EDFC/LANG.BIN (idioma.s); si no se puede, se queda el de antes, la pantalla avisa
;    (L_SINLANG) y el valor no cambia. Tras cambiarlo, la pantalla se repinta entera con la pantalla apagada y, al salir de
;    las opciones, principal.s vuelve a recorrer la carpeta (releer_lista: la lectura de LANG.BIN usó la zona de trabajo).
;  - Volumen del cartucho: el volumen del sonido de expansión (FDS, VRC6, VRC7, 5B, N163, MMC5; solo llega a la
;    consola en la Famicom). El paso va de -4 a +4 (vol_reg 0-8; el 0 = 4 = el volumen calibrado de cada chip, ver
;    hdl/rtl/n8_top.v). El lanzador lo escribe en el reg 137 del FPGA (docs/sonido-volumen.md).
;  - Diagnóstico: Sí o No (de fábrica, No). Con Sí, el menú enseña el arranque, los contadores, la tarjeta y el mando
;    en vivo (principal.s: pintar_fijos); sin él, esas filas quedan vacías y la lista tiene más sitio.
;  - Colores: Clásico, Azul, Verde o Ámbar (da la vuelta). Se ve al momento: al cambiarlo se escriben en la paleta de la
;    PPU sus tres colores (fondo, texto, elegido; principal.s: temas), y al arrancar los sube `paleta`.
;  - Último juego al encender: Sí o No (de fábrica, Sí). Con No, el arranque en frío abre la raíz con el cursor arriba.
;  - Controles y Acerca de: A o ▶ enseñan una página (botones del menú y de los juegos; autor, licencia y dirección); B, A o
;    Start vuelven a la opción.
; B o Start vuelven a la lista y lo guardan en el banco 8 (PRG-RAM con pila, $6120: "N8OP", paso, suma $5A + paso,
; opciones, suma + $A5). Opciones (opc_bits): bit 0 = diagnóstico, bit 1 = 1 si NO se abre el último juego (así un N8OP
; con 0 da «Sí»), bits 2-3 = el tema de colores, bits 4-5 = el idioma (0 inglés, 1 español, 2 portugués).
; opc_cargar (principal.s) lo lee al arrancar; si las opciones no cuadran (un N8OP de antes de que existieran), todo
; vuelve a fábrica (inglés) y el volumen sigue valiendo.
;
; Todos los textos vienen del bloque de idioma (textos.json, por su desplazamiento T_*: idioma.s). Cada pantalla es una
; lista de registros «texto, dirección de la PPU» (opc_regs); las líneas que no se traducen (versión, autor, direcciones)
; van en registros con el texto dentro (textos_fijos de principal.s).
;
; No cabe en la ROM del OS: el código va en el segmento FDSOVL, con el del FDS, en el banco 8 ($7000-$7FFF); las listas
; y tablas van en la ROM (RODATA, siempre visible en $8000-$D3FF). Se llama con el banco 8 en la ventana $6000
; (principal.s: opciones) y no cambia el reg 129 mientras corre (releer_lista lo cambia y lo deja otra vez en el 8).
; Ocupa las filas 3-27 de la pantalla: al salir, las rehace principal (pintar_fijos) y la lista vuelve a subir entera
; (subir_filas).
; Con la pantalla encendida solo escribe en la PPU justo tras esperar la NMI (VBlank), y solo lo que cambia (las
; etiquetas de la opción de antes y la nueva, o el valor que se toca): repintarlo todo no cabe en el VBlank. Las
; páginas enteras (al entrar, al cambiar de idioma y al entrar y salir de Controles) se pintan con la pantalla apagada.

        .setcpu "6502"
        .include "os.inc"
        .include "version.inc"
        .include "textos_ids.inc"

        .export opc_pantalla
        .import compon_ayuda, vol_reg, opc_bits, ppu_dir, textos_fijos, espacio, sin_scroll, repetir, subir_filas, reencender
        .import firma_opc, pintar_fijos, temas, cadena, txt_ptr, idioma_cargar, releer_lista
        .importzp ptr, nmis, botones, antes, nuevos, fila_sub, filas_pend, sel_ant

NT       = $2000
OPC      = $6120
OPCIONES = 7                    ; idioma, volumen, diagnóstico, colores, último juego, controles, acerca de
FILA_ENC = NT + 4 * 32 + 1      ; el título (la cabecera de la lista)
FILA_IDI = NT + 7 * 32 + 3      ; el idioma
FILA_VOL = NT + 10 * 32 + 3     ; el paso del volumen
FILA_DV  = NT + 13 * 32 + 3     ; el diagnóstico: Sí / No
FILA_COL = NT + 16 * 32 + 3     ; el tema de colores
FILA_UL  = NT + 19 * 32 + 3     ; el último juego: Sí / No
FILA_D1  = NT + 24 * 32 + 3     ; la descripción de la opción elegida, línea 1
FILA_D2  = NT + 25 * 32 + 3     ; y línea 2

.macro en dir
        lda     #>(dir)
        ldx     #<(dir)
        jsr     ppu_dir
.endmacro

.macro texto dir, cad
        .byte   >(dir), <(dir)
        .byte   cad, 0
.endmacro

.macro reg id, dir              ; un texto del idioma (T_*) en una dirección de la PPU
        .byte   id, >(dir), <(dir)
.endmacro

        .segment "ZEROPAGE"
opc_lp:     .res 2              ; lista de registros que pinta opc_regs

        .segment "FDSBSS"
opc_sel:    .res 1              ; opción elegida: 0 = idioma, 1 = volumen, 2 = diagnóstico, 3 = colores, 4 = último juego,
                                ; 5 = controles, 6 = acerca de
opc_ant:    .res 1              ; la elegida antes de este fotograma
opc_msk:    .res 1              ; XOR de los textos que se escriben ($80 = rojo)
opc_i:      .res 1
opc_y:      .res 1
opc_w:      .res 1              ; ancho al que rellena `rellena`
opc_tmp:    .res 1
opc_fresco: .res 1              ; lo pulsado de nuevo en este fotograma, sin las repeticiones
opc_nuevo:  .res 1              ; idioma al que se cambia
opc_idi_cambio: .res 1          ; 1 = se ha cambiado de idioma: al salir hay que volver a recorrer la carpeta
opc_fallo:  .res 1              ; 1 = no se pudo cargar el idioma: la próxima vez que se pinta, el aviso

        .segment "FDSOVL"

opc_pantalla:
        lda     #0
        sta     opc_sel
        sta     opc_idi_cambio
        sta     opc_fallo
@dibuja:                                ; (también al cambiar de idioma y al volver de Controles, con la misma opción elegida)
        lda     #0
        sta     PPUMASK
        jsr     limpiar
        lda     #<regs_opc
        sta     opc_lp
        lda     #>regs_opc
        sta     opc_lp+1
        jsr     opc_regs
        ldx     #OPCIONES - 1
@e:     stx     opc_i
        jsr     opc_etq
        ldx     opc_i
        jsr     opc_val
        ldx     opc_i
        dex
        bpl     @e
        jsr     opc_desc
        lda     opc_fallo
        beq     :+
        jsr     opc_aviso
        lda     #0
        sta     opc_fallo
:       jsr     encender                ; (Select+Start, todavía pulsados, no cuentan)
@bucle: jsr     espera_pad
        lda     nuevos
        sta     opc_fresco              ; (el idioma solo cambia con una pulsación nueva: mantener ◀ o ▶ no recarga)
        jsr     repetir                 ; mantener ◀ o ▶ repite
        lda     nuevos
        and     #%01010000              ; B o Start: volver
        beq     :+
        jmp     @salir
:
        lda     opc_sel
        sta     opc_ant
        cmp     #5                      ; Controles y Acerca de: A o ▶ abren su página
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
:       lda     opc_sel                 ; la elección ha cambiado: se repintan lo de la de antes y la nueva
        cmp     opc_ant
        beq     :+
        jsr     opc_mueve
:       lda     nuevos
        and     #%00000011              ; ◀ o ▶: cambia el valor de la opción elegida y se repinta solo ese
        beq     @sin
        lda     opc_sel
        bne     @otra
        lda     opc_fresco              ; el idioma: lee la SD (varios fotogramas) y repinta la pantalla entera
        and     #%00000011
        beq     @sin
        jsr     opc_idioma
        jmp     @dibuja
@otra:  jsr     opc_cambia
        ldx     opc_sel
        jsr     opc_val
@sin:   lda     nuevos
        beq     @bucle
        jsr     sin_scroll              ; (algo se ha escrito en la PPU)
        jmp     @bucle
@ctl:   lda     #0
        sta     PPUMASK
        jsr     limpiar
        ldx     opc_sel
        lda     pag_tr_lo-5,x
        sta     opc_lp
        lda     pag_tr_hi-5,x
        sta     opc_lp+1
        lda     pag_fj_lo-5,x
        sta     ptr
        lda     pag_fj_hi-5,x
        sta     ptr+1
        jsr     textos_fijos
        jsr     opc_regs
        jsr     encender
@cw:    jsr     espera_pad              ; B, A o Start: otra vez las opciones
        lda     nuevos
        and     #%11010000
        beq     @cw
        jmp     @dibuja
@salir: jsr     opc_guardar
        lda     #0
        sta     PPUMASK
        lda     opc_idi_cambio          ; idioma nuevo: la carpeta otra vez (deja el banco 8 en la ventana)
        beq     :+
        jsr     releer_lista
:       jsr     pintar_fijos            ; las filas 3, 5 y 27 según el diagnóstico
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
        jsr     espera_nmi
        lda     antes
        eor     #$FF
        and     botones
        sta     nuevos
        lda     botones
        sta     antes
        rts

espera_nmi:
        lda     nmis
@vb:    cmp     nmis
        beq     @vb
        rts

; Cierra lo escrito en este VBlank (el scroll otra vez a cero) y espera al siguiente.
fin_paso:
        jsr     sin_scroll
        jmp     espera_nmi

; Cambio de opción elegida (ya estamos justo tras la NMI): no cabe todo en un VBlank, así que se reparte en cuatro
; fotogramas: lo de la opción de antes (en blanco), lo de la nueva (en rojo) y las dos líneas de su descripción.
opc_mueve:
        ldx     opc_ant
        jsr     opc_etq
        ldx     opc_ant
        jsr     opc_val
        jsr     fin_paso
        ldx     opc_sel
        jsr     opc_etq
        ldx     opc_sel
        jsr     opc_val
        jsr     fin_paso
        lda     #0
        sta     opc_msk
        en      FILA_D1
        ldx     opc_sel
        lda     desc1,x
        jsr     opc_una
        jsr     fin_paso
        en      FILA_D2
        ldx     opc_sel
        lda     desc2,x
        jsr     opc_una
        jmp     fin_paso                ; (lo pulsado entretanto se lee en el siguiente fotograma)

; Las dos líneas de la descripción de la opción elegida (con la pantalla apagada).
opc_desc:
        lda     #0
        sta     opc_msk
        en      FILA_D1
        ldx     opc_sel
        lda     desc1,x
        jsr     opc_una
        en      FILA_D2
        ldx     opc_sel
        lda     desc2,x
; Una línea de descripción: A = texto ($FF = ninguno), rellena con espacios hasta las 28 columnas.
opc_una:
        ldy     #0
        cmp     #$FF
        beq     @r
        tax
        jsr     txt_ptr
        jsr     cadm
@r:     lda     #28
        jmp     rellena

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

; Pinta la lista de registros (opc_lp): cada uno es el texto del idioma (T_*) y su dirección en la PPU; acaba en $FF.
opc_regs:
        ldy     #0
@r:     lda     (opc_lp),y
        cmp     #$FF
        beq     @fin
        tax
        jsr     txt_ptr
        iny
        lda     (opc_lp),y
        pha
        iny
        lda     (opc_lp),y
        tax
        pla
        jsr     ppu_dir
        sty     opc_y
        jsr     cadena
        ldy     opc_y
        iny
        bne     @r
@fin:   rts

; Rellena con espacios hasta A columnas (Y = las ya escritas), con el XOR de opc_msk.
rellena:
        sta     opc_w
@p:     cpy     opc_w
        bcs     @f
        jsr     espm
        iny
        bne     @p
@f:     rts

; Un carácter (A) o un espacio con el XOR de opc_msk; no tocan X ni Y.
espm:   lda     #' '
pon:    eor     opc_msk
        sta     PPUDATA
        rts

; Escribe el texto de 0 terminado de ptr con el XOR de opc_msk; deja en Y las letras.
cadm:   ldy     #0
@c:     lda     (ptr),y
        beq     @f
        eor     opc_msk
        sta     PPUDATA
        iny
        bne     @c
@f:     rts

; Tras «◀ » y el valor (Y = las letras del valor): « ▶» pegada al valor y el resto de la fila en blanco hasta 28 columnas
; (borra un valor anterior más largo).
cola:   iny
        iny                             ; («◀ »)
        jsr     espm
        lda     #C_CURSOR
        jsr     pon
        iny
        iny                             ; (« ▶»)
        lda     #28
        jmp     rellena

; opc_msk = $80 (rojo) si la opción X es la elegida; si no, 0.
msk_de: lda     #0
        cpx     opc_sel
        bne     :+
        lda     #$80
:       sta     opc_msk
        rts

; La etiqueta de la opción X (en rojo si es la elegida), en su fila.
opc_etq:
        jsr     msk_de
        lda     etq_hi,x
        pha
        lda     etq_lo,x
        pha
        lda     etq_id,x
        tax
        jsr     txt_ptr
        pla
        tax
        pla
        jsr     ppu_dir
        jmp     cadm

; ◀ ▶ sobre el idioma: el siguiente o el anterior (da la vuelta). Lo carga de LANG.BIN; si no se puede, el valor no
; cambia y se pide el aviso (opc_fallo) para el repintado.
opc_idioma:
        lda     opc_bits
        and     #%110000
        lsr
        lsr
        lsr
        lsr
        tax                             ; el idioma de ahora
        lda     opc_fresco
        lsr
        bcc     @menos
        inx                             ; ▶: el siguiente
        cpx     #3
        bcc     @pon
        ldx     #0
        beq     @pon
@menos: dex                             ; ◀: el anterior
        bpl     @pon
        ldx     #2
@pon:   stx     opc_nuevo
        txa
        jsr     idioma_cargar
        bcs     @falla
        lda     opc_nuevo
        asl
        asl
        asl
        asl
        sta     opc_tmp
        lda     opc_bits
        and     #%001111
        ora     opc_tmp
        sta     opc_bits
        lda     #1
        sta     opc_idi_cambio
        rts
@falla: lda     #1
        sta     opc_fallo
        rts

; El aviso de que no se pudo cargar el idioma, en el lugar de la descripción (el idioma no tiene) y de la ayuda de la fila 26.
opc_aviso:
        lda     #0
        sta     opc_msk
        en      FILA_D1
        ldx     #T_M0 + 2 * L_SINLANG
        jsr     txt_ptr
        jsr     cadena
        lda     #28
        jsr     rellena
        en      NT + 26 * 32 + 1
        ldx     #T_A0 + 2 * L_SINLANG
        jsr     txt_ptr
        jsr     cadena
        lda     #30
        jsr     rellena
        rts

; ◀ (bit 1 de nuevos) o ▶ (bit 0) sobre la opción elegida (no el idioma: opc_idioma).
opc_cambia:
        lda     opc_sel
        cmp     #1
        beq     @vol
        cmp     #3
        bcc     @diag
        beq     @col
        cmp     #4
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
@dn:    and     #%111110
@st:    sta     opc_bits
        rts
@ult:   lda     nuevos                  ; ▶ = Sí (bit 1 a 0), ◀ = No (bit 1 a 1)
        lsr
        lda     opc_bits
        bcc     @un
        and     #%111101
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
@cm:    and     #%1100
        sta     opc_tmp
        lda     opc_bits
        and     #%110011
        ora     opc_tmp
        jmp     @st

; El valor de la opción X (en rojo si es la elegida); Controles y Acerca de no tienen.
opc_val:
        cpx     #5
        bcs     @n
        lda     val_hi,x
        pha
        lda     val_lo,x
        pha
@n:     rts                             ; (con valor: salta a su rutina con este rts; sus -1 están en las tablas)

; El idioma: «◀ English ▶» (la flecha pegada al nombre).
opc_idi:
        ldx     #0
        jsr     msk_de
        en      FILA_IDI
        lda     #C_IZQ
        jsr     pon
        jsr     espm
        lda     opc_bits
        and     #%110000
        lsr
        lsr
        lsr                             ; 2 x idioma: el nombre está en T_O_LEN + 2 x idioma
        clc
        adc     #T_O_LEN
        tax
        jsr     txt_ptr
        jsr     cadm
        jsr     cola
        rts

; El diagnóstico y el último juego, «◀ No ▶» o «◀ Sí ▶».
opc_diag:
        ldx     #2
        jsr     msk_de
        en      FILA_DV
        lda     opc_bits
        and     #1
        jmp     si_no
opc_ult:
        ldx     #4
        jsr     msk_de
        en      FILA_UL
        lda     opc_bits
        and     #2                      ; (bit 1 a 1 = No)
        eor     #2
si_no:  pha
        lda     #C_IZQ
        jsr     pon
        jsr     espm
        pla
        ldx     #T_O_NO
        cmp     #0
        beq     :+
        ldx     #T_O_SI
:       jsr     txt_ptr
        jsr     cadm
        jsr     cola
        rts

; El tema: «◀ Clásico ▶» y sus tres colores en la paleta de la PPU (la vista previa).
opc_color:
        ldx     #3
        jsr     msk_de
        en      FILA_COL
        lda     #C_IZQ
        jsr     pon
        jsr     espm
        lda     opc_bits
        and     #%1100
        lsr                             ; 2 x tema: el nombre está en T_O_T0 + 2 x tema
        clc
        adc     #T_O_T0
        tax
        jsr     txt_ptr
        jsr     cadm
        jsr     cola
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

; El paso en pantalla: «◀ -2 ▶  ===------» (signo, cifra y una barra de 9 en una columna fija).
opc_valor:
        ldx     #1
        jsr     msk_de
        en      FILA_VOL
        lda     #C_IZQ
        jsr     pon
        jsr     espm
        ldx     #'+'
        lda     vol_reg
        sec
        sbc     #4
        bcs     @pos
        eor     #$FF                    ; negativo: el valor absoluto (acarreo = 0: +1)
        adc     #1
        ldx     #'-'
@pos:   bne     @sig
        ldx     #0                      ; el 0, sin signo
@sig:   ora     #'0'
        pha
        ldy     #2                      ; (letras escritas: «◀ »)
        txa
        beq     @s0
        jsr     pon
        iny
@s0:    pla
        jsr     pon
        iny
        jsr     espm
        lda     #C_CURSOR
        jsr     pon
        iny
        iny
        lda     #8                      ; la barra siempre en la misma columna
        jsr     rellena
        ldx     #0
@b:     lda     #C_BLOQUE
        cpx     vol_reg
        bcc     @p
        beq     @p
        lda     #'-'
@p:     jsr     pon
        inx
        cpx     #9
        bne     @b
        tya
        clc
        adc     #9
        tay
        lda     #28
        jmp     rellena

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
        and     #%111111
        sta     OPC+6
        clc
        adc     #$A5
        sta     OPC+7
        rts

; ------------------------------------------------------------------------------------------------ listas y tablas (en la ROM)
        .segment "RODATA"

; Etiquetas de las opciones: texto y dirección de la PPU (columna 1)
etq_id:     .byte   T_O_IDI, T_O_VOL, T_O_DIA, T_O_COL, T_O_ULT, T_O_CTL, T_O_ACD
etq_hi:     .byte   >(NT + 6 * 32 + 1), >(NT + 9 * 32 + 1), >(NT + 12 * 32 + 1), >(NT + 15 * 32 + 1), >(NT + 18 * 32 + 1)
            .byte   >(NT + 21 * 32 + 1), >(NT + 22 * 32 + 1)
etq_lo:     .byte   <(NT + 6 * 32 + 1), <(NT + 9 * 32 + 1), <(NT + 12 * 32 + 1), <(NT + 15 * 32 + 1), <(NT + 18 * 32 + 1)
            .byte   <(NT + 21 * 32 + 1), <(NT + 22 * 32 + 1)
; Rutinas que pintan el valor de las cinco primeras (menos 1: opc_val salta a ellas con un RTS)
val_lo:     .byte   <(opc_idi - 1), <(opc_valor - 1), <(opc_diag - 1), <(opc_color - 1), <(opc_ult - 1)
val_hi:     .byte   >(opc_idi - 1), >(opc_valor - 1), >(opc_diag - 1), >(opc_color - 1), >(opc_ult - 1)
; Descripción de la opción elegida, línea 1 y 2 ($FF = ninguna)
desc1:      .byte   $FF, T_O_VN1, T_O_DN, $FF, T_O_UN, T_O_PAG, T_O_PAG
desc2:      .byte   $FF, T_O_VN2, $FF, $FF, $FF, $FF, $FF
; Páginas de Controles y Acerca de: lista de textos del idioma y lista de textos fijos
pag_tr_lo:  .byte   <regs_ctl, <regs_acd
pag_tr_hi:  .byte   >regs_ctl, >regs_acd
pag_fj_lo:  .byte   <fijos_ctl, <fijos_acd
pag_fj_hi:  .byte   >fijos_ctl, >fijos_acd

; Los textos de la pantalla de opciones que no cambian con la opción elegida
regs_opc:
        reg     T_O_TIT, FILA_ENC
        reg     T_O_A1,  NT + 26 * 32 + 1
        reg     T_O_A2,  NT + 27 * 32 + 1
        .byte   $FF

regs_ctl:
        reg     T_O_CTL, FILA_ENC
        reg     T_C_L,   NT + 6 * 32 + 1
        reg     T_C1,    NT + 7 * 32 + 2
        reg     T_C2,    NT + 8 * 32 + 2
        reg     T_C3,    NT + 9 * 32 + 2
        reg     T_C4,    NT + 10 * 32 + 2
        reg     T_C5,    NT + 11 * 32 + 2
        reg     T_C6,    NT + 12 * 32 + 2
        reg     T_C_J,   NT + 14 * 32 + 1
        reg     T_C7,    NT + 15 * 32 + 2
        reg     T_C8,    NT + 16 * 32 + 2
        reg     T_C9,    NT + 17 * 32 + 2
        reg     T_C10,   NT + 18 * 32 + 2
        reg     T_C_V,   NT + 27 * 32 + 1
        .byte   $FF
fijos_ctl:
        .byte   $FF

regs_acd:
        reg     T_D_TIT, FILA_ENC
        reg     T_D1,    NT + 7 * 32 + 1
        reg     T_D2,    NT + 8 * 32 + 1
        reg     T_D3,    NT + 10 * 32 + 1
        reg     T_D4,    NT + 12 * 32 + 1
        reg     T_D5,    NT + 14 * 32 + 1
        reg     T_D6,    NT + 19 * 32 + 1
        reg     T_C_V,   NT + 27 * 32 + 1
        .byte   $FF
fijos_acd:
        texto   NT + 6 * 32 + 1,        {"OpenFirmware N8 v", VERSION_OS}
        texto   NT + 11 * 32 + 2,       "Luisk Aycardi"
        texto   NT + 15 * 32 + 2,       "github.com/LuiskAycardi/"
        texto   NT + 16 * 32 + 2,       "OpenFirmware-EverDrive-N8-"
        texto   NT + 17 * 32 + 2,       "ChinaVersion"
        texto   NT + 20 * 32 + 2,       "ko-fi.com/luiskaycardi"
        .byte   $FF
