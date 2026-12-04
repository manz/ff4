"""
Dialog/text VWF rendering engine: control-code parser (`parse`), per-glyph blit (`vwf_putchar`), tile-position
tracking (`dialog_vwf.tile_pos`, `.bits_left`), button-glyph + ending-symbol drawing, and the gil-window tilemaps.
"""
.import "core/preamble"
.include "core/bank20.i"
.include "core/libmz.i"
.include "dialog/vwf.i"
.include "dialog_labels.i"  ; build/gen: utils/dialog_labels.py
.include "dialog/vblank_upload.i"
.table "text/ff4_menus.tbl"
.import "core/libmz"
.import "dialog/pointers"
.import "core/assets"
.import "core/bank20_helpers"
.import "dialog/kerning"
.import "core/vanilla"
.import "core/sram_layout"
.import "dialog/vblank_upload"

.scope field_vwf {
    """SRAM: $70:0000 save, $2000 sram_layout.s, $7000 vwf_ram.s, $7100 battle render state, $7200 rolling_state.i."""
    tile_buffer = DIALOG_TILE_BUFFER
}

.alloc _vwf_block in bank20_reloc {
wait_for_action_button:
"""RTL trampoline that polls the gamepad until the action button is pressed (delegates to `_waitpad`)."""
    jsr.w _waitpad
    rtl

_get_action_button_id:
    lda.l button_mapping
    bne _custom_mapping
    lda.b #0x00
    xba
    lda.b #0x00
    rts
_custom_mapping:
    lda.b #0x00
    xba
    lda.l confirm_button  ; action button id location
    rts

    .macro _make_color(r, g, b) {
        red := ( r >> 3 ) & 0b11111
        blue := ( b >> 3 ) & 0xb11111
        green := ( g >> 3 ) & 0xb11111
        .dw ( blue << 10 ) + ( green << 5 ) + red
    }

    .macro hex_color(color) {
    """Emit a 15-bit BGR SNES palette word from a 24-bit literal."""
        _make_color(color & 0xff, ( color >> 8 ) & 0xff, ( color >> 16 ))
    }


_button_colors:
; 0: A button
    _make_color(0xeb, 0x1a, 0x1d)
    _make_color(120, 10, 12)
; 1: B button
    _make_color(0xfe, 0xce, 0x15)
    _make_color(136, 108, 0)
; 2: X button
    _make_color(0x07, 0x49, 0xb4)
    _make_color(0, 53, 144)
; 3: Y button
    _make_color(0x00, 0x8d, 0x45)
    _make_color(0, 70, 34)
; 4: Select
    .dw 0b0011110111101111
    .dw 0b0001110011100111


update_palette:
"""
Refresh the dialog/menu palettes from the window colour ($16AA), and the action button's colour + shadow pair
from `_button_colors`.
"""


    ldx.w window_color
    stx.w color_palettes + 2
    stx.w color_palettes + 0xa
    stx.w color_palettes + 0x12
; shadow: black
    ldx.w #0x0000
    stx.w color_palettes + 0x14
    pha
    jsr.w _get_action_button_id

    cmp #0x04
    bcc _proceed
    ldx.w #5
_proceed:
    asl
    asl
    tax

    rep #0x20
    lda.l _button_colors, x  ; color
    sta.w color_palettes + 0x16
    lda.l _button_colors + 2, x  ; shadow color
    sta.w color_palettes + 0x14
    sep #0x20
    lda #0x00
    xba
    pla
    rtl

window_palette:
"""4 dialog/menu sub-palettes (4 colours each, BGR15)."""
; Palette 1, normal text
    .db 0x00, 0x00
    .db 0x00, 0x40
    .db 0xCE, 0x39
    .db 0xFF, 0x7F

; Palette 2, greyed out text: the grey is replaced with black
    .db 0x00, 0x00
    .db 0x00, 0x40
    .db 0x00, 0x00
    .db 0xff, 0x7f

; Palette  3, yellow
    .db 0x00, 0x00
    .db 0x00, 0x40
    .db 0x80, 0x02
    .db 0x7F, 0x03

; Palette 4, red
    .db 0x00, 0x00
    .db 0x00, 0x40
    .db 0xFF, 0x40
    .db 0x7F, 0x2E

    _vram_tile_set_pointer = 0x6800
    _vram_tile_map_pointer = 0x2C00
    WRAM = field_vwf.tile_buffer


vwfinit:
"""Dialog VWF init: clear the tile buffer, upload it and the 8x8 font to VRAM, point BG3 CHR at $6000."""


    jsr.w _clr
    lda.b #0x00
    sta.l window_map_sent  ; the first letter sends the window's tilemap

    vblank_upload_push(WRAM, _vram_tile_set_pointer, 0x0690)
    jsr.w vblank_upload.wait
    vblank_upload_push(WRAM, _vram_tile_set_pointer + 0x348, 0x0690)
    jsr.w vblank_upload.wait

; copy the 8x8 font tileset
    vblank_upload_push(0x0AF000, 0x6000, 0x800)
    jsr.w vblank_upload.wait
    vblank_upload_push(0x0AF000 + 0x800, 0x6000 + 0x400, 0x800)
    jsr.w vblank_upload.wait
    jsr.w wait_for_vblank

; BG3 CHR at $6000
    lda ppu.BG34NBA
    and #0xF0
    clc
    adc #0x06
    sta ppu.BG34NBA

    rtl

vwfstart:
"""Dialog VWF entry: A = 8, X/Y = 16 bits, FastROM on, then the parser loop over the dialog stream."""


    sep #0x20
    rep #0x10

    lda.b #0x01
    sta.w cpu_regs.MEMSEL

    lda #0
    jsr.w setup_font

    php
    sep #0x20
    .macro _clear_16_bit(var) {
        stz.b var
        stz.b var + 1
    }
    _clear_16_bit(dialog_vwf.counter)
    _clear_16_bit(dialog_vwf.current_char)
    _clear_16_bit(dialog_vwf.bits_left)
    _clear_16_bit(dialog_vwf.old_tile_pos)
    _clear_16_bit(dialog_vwf.tile_pos)
    plp

    lda.b #0x08
    sta.b dialog_vwf.bits_left

    jsr.l vwfinit

    jsr.w load_letter
    bra _firstrun

main:
"""Per-character main loop."""
    jsr.w load_letter_inc

_firstrun:
    jmp.w parse
    bra main

_fin:
; clear B: NPC sprite positions and collision tables get corrupted otherwise
    xba
    lda.b #0
    xba
    rtl

; Parsing

parse:
"""Dialog control-code dispatcher."""

; Message Break
    cmp #0x00
    bne _nxt1
    lda #0x01
    sta 0xDE
    jsr.w _draw_button
    jsr.w _show_if_whole_pages
    jsr.w _scroll_last_page
    jmp.w _fin

_nxt1:
    cmp #0x01
    bne _nxt2
    jmp.w _newline

_nxt2:
    cmp #0x02
    bne _nxt3
    jmp.w space

_nxt3:
; Music change
    cmp #0x03
    bne _nxt4
    jmp.w _musique

_nxt4:
; Character names
    cmp #0x04
    bne _nxt5
    jmp.w _display_character_name

_nxt5:

; wait
    cmp #0x05
    bne _nxt6
    jmp.w _code05

_nxt6:
; Close window after dialog end
    cmp #0x06
    bne _nxt7
    lda #0x02
    sta 0xde
    jmp.w _fin
; Display item

_nxt7:
    cmp #0x07
    bne _nxt8
    jmp.w _code07

; display gils count

_nxt8:
    cmp #0x08
    bne _nxt_fb
    jmp.w _code08

_nxt_fb:
    cmp #0xFB
    bne _nxt_fb_wait
    jmp.w _timed_page_turn
_nxt_fb_wait:
    cmp #0xFC
    bne _nxt_fc
    jmp.w _suit3

_nxt_fc:
    cmp #0xFE
    bne _nxt_fe
    jsr.w load_letter_inc
    jsr.w setup_font
    jmp.w main

_nxt_fe:

    jsr.w _makeptr
    jsr.w _shift_new
    jsr.w _wdisplay

    jmp.w main


; Space

space:
"""Space control code ($02): advance tile cursor."""
    jsr.w load_letter_inc
    clc
    adc.b dialog_vwf.tile_pos
    jmp.w main

; Gil amount

_code08:
    lda.w gil_amount
    sta.b 0x30
    lda.w gil_amount + 1
    sta.b 0x31
    lda.w gil_amount + 2
    sta.b 0x32
    jsr.l field_hex_to_dec

    ldx.w #0x0000

_loop_b5c3:
    lda.b 0x36, x
    cmp #0x80
    bne _loop_b5d2
    inx
    cpx.w #0x0005
    beq _loop_b5d2
    jmp.w _loop_b5c3

_loop_b5d2:
    lda #0x00
    xba
    lda.b 0x36, x
    phx
    phy

    sta.b dialog_vwf.current_char  ; draw through the VWF

    jsr.w _makeptr
    jsr.w _shift_new
    jsr.w _wdisplay

    ply
    plx

    inx
    cpx.w #0x0006
    bne _loop_b5d2

    jmp.w main

; Character name

_display_character_name:
    {
        jsr.w load_letter_inc
        xba
        lda #0x00
        xba

        asl
        pha
        asl
        clc
        adc 1, s
        tax
        pla

        ldy.w #0x0000
next:
        lda #0x00
        xba
        lda.w character_names, x
; names are stored in menu codes: draw the dialog code of the same letter (B is 0 here)
        phx
        tax
        lda.l name_codes, x
        plx
        sta.b dialog_vwf.current_char
        cmp #0xFF
        beq exit

; the kerning pair is this letter and the next: a name's letters are not in the stream load_letter reads
        lda #0xFF
        cpy.w #0x0005
        beq _last_letter
        lda.w character_names + 1, x
        phx
        tax
        lda.l name_codes, x
        plx
_last_letter:
        sta.b dialog_vwf.current_char + 1

        phx
        phy
        jsr.w _makeptr
        jsr.w _shift_new
        jsr.w _wdisplay
        ply
        plx

suite:
        inx

        iny
        cpy.w #0x0006
        beq exit
        jmp.w next
exit:
        jmp.w main
    }
; New line

_newline:
"""Newline control code ($01): reset dialog_vwf.bits_left and snap dialog_vwf.tile_pos."""
    lda.b no_wait_for_action
    cmp.b #SCROLL_LINES
    bne _page_line
    jsr.w _scroll_line
    jmp.w main
_page_line:
    rep #0x20
    lda.w #8
    sep #0x20

    sta.b dialog_vwf.bits_left

    lda.b dialog_vwf.tile_pos
    clc
;Second line
    cmp #0x1A + 1
    bcs _suit

    lda.b #0x1A
    sta.b dialog_vwf.tile_pos
    bra end

_suit:
"""Snap dialog_vwf.tile_pos to line 3 ($34)."""

;Third Line
    cmp #0x34 + 1
    bcs _suit2
    lda.b #0x34
    sta.b dialog_vwf.tile_pos
    bra end

_suit2:

;Fourth Line
    cmp #0x4E + 1
    bcs _suit3

    lda.b #0x4E
    sta.b dialog_vwf.tile_pos
    bra end

_suit3:
; past the fourth line (or code $FC): new page
    lda.b no_wait_for_action
    cmp.b #SCROLL_LINES
    bne _page_turn
    jsr.w _scroll_page_end
    jmp.w main
_page_turn:
    jsr.w _draw_button
    jsr.w _show_if_whole_pages  ; before `_clr` empties the page
    lda.b #0x08
    sta.b dialog_vwf.bits_left

    stz.b dialog_vwf.current_char
    stz.b dialog_vwf.tile_pos
    jsr.w _clr
    jsr.w _waitpad
    jsr.w _wdisplay
    jmp.w main

_timed_page_turn:
"""
Code $FB, `[timed_new]`: a new page that waits for no button. `_waitpad` in the prologue's no-wait mode, for this
turn only: a reading time instead of the action button, then the page cleared and uploaded as any page turn does.
The ending's vignettes need it: in vanilla each fits a single window and closes on its own.
"""
    lda.b no_wait_for_action
    pha
    lda.b #0x01
    sta.b no_wait_for_action

    lda.b #0x08
    sta.b dialog_vwf.bits_left

    stz.b dialog_vwf.current_char
    stz.b dialog_vwf.tile_pos
    jsr.w _clr
    jsr.w _waitpad
    pla
    sta.b no_wait_for_action
    jsr.w _wdisplay

end:
"""Common _newline tail."""

    jmp.w main

_scroll_last_page:
"""At the message's end: in SCROLL_LINES, the last page scrolled in, then the font tiles the fifth line set used."""
    lda.b no_wait_for_action
    cmp.b #SCROLL_LINES
    bne _not_scrolling
    jsr.w _scroll_page_end
    vblank_upload_push(_FONT + _FIFTH_SET_TILE * 16, _BG3_CHR + _FIFTH_SET_TILE * 8, _LINE_BYTES)
    jsr.w vblank_upload.wait
    lda.b #0x00
    sta.l scroll_lines.line
    sta.l scroll_lines.set
    sta.l scroll_lines.page_lines
_not_scrolling:
    rts

_scroll_page_end:
"""
SCROLL_LINES, at a page's end ($FC, $00): its unfinished line shown, then blank lines up to its 4, as vanilla's
auto-scroll took the text a page (4 lines, 64 pixels) at a time. M = 8, X = 16 bits.
"""
    {
        rep #0x20
        lda.b dialog_vwf.tile_pos
        sep #0x20
        bne _unfinished
        lda.b dialog_vwf.bits_left
        cmp.b #0x08
        beq _pad
_unfinished:
        jsr.w _scroll_line
_pad:
        lda.l scroll_lines.page_lines
        beq _whole
        jsr.w _scroll_line
        bra _pad
_whole:
        stz.b dialog_vwf.current_char
        rts
    }

    _FONT := 0x0AF000  ; the 8x8 font vwfinit copies to BG3
    _BG3_CHR := 0x6000
    _LINE_BYTES := 0x340  ; a line: 26 columns of two 2bpp tiles (8x16)
    _FIFTH_SET_TILE := 0x80  ; the fifth line set borrows font tiles the prologue never shows

_scroll_line:
"""
SCROLL_LINES, at a line's end: the line rendered unseen in the buffer's first line goes just below the band, then
scrolls up into it, as vanilla's auto-scroll did: a pixel every 8 frames, 16 a line. Five tile sets turn: four lines
fill the band, a fifth enters as the top one leaves. The BG3 tilemap's 32 rows are 16 line slots; `$bb`, the band's
scroll (set by the window IRQ each frame), wraps with them. The buffer is cleared for the next line. M = 8, X = 16 bits.
"""
    {
        _COLUMNS := 0x1A
        _MARGIN := 3  ; blank columns left of a line
        _ROW_WORDS := 0x20
        _ROW_MAP := WRAM + _LINE_BYTES  ; the line's two tilemap rows, built in the buffer's second line
        _BLANK := 0x2000  ; tile 0, in front
        _BELOW_BAND := 4  ; line slots from the band's top to the slot just below it
        _SLOTS := 16
        _SETS := 5
        _PIXEL_FRAMES := 8
        _LINE_PIXELS := 16
        _BAND_SCROLL := 0xBB
        php
        rep #0x30
        pha
        phx
        phy
        lda.l scroll_lines.set
        and.w #0x00FF
        asl
        tax
        lda.l _set_tiles, x
        pha  ; the set's first tile
        ora.w #_BLANK
        tay
        ldx.w #0x0000
_column:
        lda.w #_BLANK
        cpx.w #_MARGIN * 2
        bcc _blank
        cpx.w #( _MARGIN + _COLUMNS ) * 2
        bcs _blank
        tya
        sta.l _ROW_MAP, x  ; the column's top tile, its bottom one next
        inc
        sta.l _ROW_MAP + _ROW_WORDS * 2, x
        inc
        tay
        bra _next
_blank:
        sta.l _ROW_MAP, x
        sta.l _ROW_MAP + _ROW_WORDS * 2, x
_next:
        inx
        inx
        cpx.w #_ROW_WORDS * 2
        bne _column

        lda.w #0x00FF & ( WRAM >> 16 )
        sta.l vblank_uploads.bank
        pla
        asl
        asl
        asl
        clc
        adc.w #_BG3_CHR
        tay
        ldx.w #WRAM & 0xFFFF
        lda.w #_LINE_BYTES
        jsr.w vblank_upload.push
        lda.l scroll_lines.line
        clc
        adc.w #_BELOW_BAND
        and.w #_SLOTS - 1
        xba  ; 64 words a slot
        lsr
        lsr
        clc
        adc.w #_vram_tile_map_pointer
        tay
        ldx.w #_ROW_MAP & 0xFFFF
        lda.w #_ROW_WORDS * 2 * 2
        jsr.w vblank_upload.push
        jsr.w vblank_upload.wait

        sep #0x20
        lda.l scroll_lines.line
        inc
        and.b #_SLOTS - 1
        sta.l scroll_lines.line
        lda.l scroll_lines.set
        inc
        cmp.b #_SETS
        bne _set
        lda.b #0x00
_set:
        sta.l scroll_lines.set
        lda.l scroll_lines.page_lines
        inc
        and.b #0x03
        sta.l scroll_lines.page_lines

        ldy.w #_LINE_PIXELS
_pixel:
        lda.b #_PIXEL_FRAMES
_frame:
        jsr.w wait_for_vblank
        dec
        bne _frame
        inc.b _BAND_SCROLL
        dey
        bne _pixel

        jsr.w _clr
        rep #0x20
        stz.b dialog_vwf.tile_pos
        sep #0x20
        lda.b #0x08
        sta.b dialog_vwf.bits_left
        rep #0x30
        ply
        plx
        pla
        plp
        rts
    }

_set_tiles:
; each line set's first tile: four after the page's tiles, the fifth in the font
    .dw 0x100, 0x134, 0x168, 0x19C, _FIFTH_SET_TILE

_draw_button:
    {
        lda.b no_wait_for_action
        cmp.b #WHOLE_PAGES
        bcs _no_button  ; the page turns by itself
        jsr.w _get_action_button_id
        cmp #4  ; select
        bne _normal_button
        lda #0xa5
        bra _store
_normal_button:
        lda #0xa4
_store:
        sta.b dialog_vwf.current_char
        jsr.w _draw_ending_symbol
_no_button:
        rts
    }

_show_if_whole_pages:
"""In WHOLE_PAGES, show the page just completed. M = 8 bits; A clobbered."""
    lda.b no_wait_for_action
    cmp.b #WHOLE_PAGES
    bne _shown
    jsr.w _show_whole_page
_shown:
    rts

_show_whole_page:
"""
WHOLE_PAGES (Mysidia's legend), told as vanilla did: on the window's blue, the page's lines appear one at a time, each
line its own palette, its text colour rising from the paper's blue to a pale yellow (vanilla's $4000 | i | i << 5,
i a step every 8 frames: 256 frames a line). The page then sinks back into the blue before the next one; the first
page fades the screen in, the last one fades it out. Each page sits centred on the screen: no window IRQ splits
BG3 while `$df` is 0. The page's tiles and tilemap only change between pages.
"""
    {
        _BRIGHTNESS := 0x80  ; the field's INIDISP shadow
        _FULL := 0x0F
        _FADE_FRAMES := 4  ; a brightness step
        _LAST_PAGE := 0xDE  ; set by the $00 terminator
        _PALETTES := 0x7E0CDB  ; the CGRAM shadow: BG palettes, 4 colours each; colour 0 of the first is the backdrop
        _PALETTE := 8  ; bytes
        _PAPER := 2  ; colour 1, in bytes
        _SHADOW := 4  ; colour 2
        _TEXT := 6  ; colour 3
        _BLUE := 0x4000  ; vanilla's window blue: the paper, the backdrop, and a hidden line's text
        _STEPS := 32
        _STEP_FRAMES := 8
        _SINK_FRAMES := 2  ; a step as the page sinks back
        _HOLD := 0x78  ; frames the whole page stays up
        _LINE_COLUMNS := 0x1A
        _LINES := 4
        _WINDOW_HEIGHT := 0xDF  ; non-zero, the field NMI arms the window IRQ, which splits BG3's scroll
        _SCREEN_MIDDLE := 112
        _FULL_WINDOW := 8  ; `$df`: the height the window opened to

        rep #0x30
        lda.b dialog_vwf.tile_pos  ; the page's lines: the line the parser stopped in, and those before it
        ldx.w #_PALETTE * _LINES
        cmp.w #_LINE_COLUMNS * 3
        bcs _counted
        ldx.w #_PALETTE * 3
        cmp.w #_LINE_COLUMNS * 2
        bcs _counted
        ldx.w #_PALETTE * 2
        cmp.w #_LINE_COLUMNS
        bcs _counted
        ldx.w #_PALETTE
_counted:
        phx  ; 1,s: past the page's last line's palette, in bytes (8 a line)
        lda.w #_BLUE
        sta.l _PALETTES
        ldx.w #0x0000
_hide:
        sta.l _PALETTES + _PAPER, x
        sta.l _PALETTES + _SHADOW, x
        sta.l _PALETTES + _TEXT, x
        txa
        clc
        adc.w #_PALETTE
        tax
        lda.w #_BLUE
        cpx.w #_LINES * _PALETTE
        bne _hide
        sep #0x20
        vblank_upload_push(WRAM, _vram_tile_set_pointer, 0x0690)
        jsr.w vblank_upload.wait
        vblank_upload_push(WRAM + 0x690, _vram_tile_set_pointer + 0x348, 0x0690)  ; bytes, words
        jsr.w vblank_upload.wait
        vblank_upload_push(_legendmap, _vram_tile_map_pointer, _endlegendmap - _legendmap)
        jsr.w vblank_upload.wait
        stz.b _WINDOW_HEIGHT  ; no window IRQ: BG3's scroll is the page's own
        lda.b #0x00  ; the text screen, BG3's right half
        sta.w ppu.BG3HOFS
        lda.b #0x01
        sta.w ppu.BG3HOFS
        lda 1, s  ; the page's lines * 8, centred: its top at 112 - lines * 8
        sec
        sbc.b #_SCREEN_MIDDLE
        sta.w ppu.BG3VOFS
        stz.w ppu.BG3VOFS

        lda.b _BRIGHTNESS
        bne _shown_in
_brighter:
        jsr.w _fade_step
        inc.b _BRIGHTNESS
        lda.b _BRIGHTNESS
        cmp.b #_FULL + 1
        bne _brighter
        dec.b _BRIGHTNESS
_shown_in:

        rep #0x30
        ldx.w #0x0000
_line:
        ldy.w #0x0000
_rise:
        tya
        jsr.w _text_colour
        sta.l _PALETTES + _TEXT, x
        lda.w #_STEP_FRAMES
        jsr.w _frames
        iny
        cpy.w #_STEPS
        bne _rise
        txa
        clc
        adc.w #_PALETTE
        tax
        cmp 1, s
        bne _line
        plx

        lda.w #_HOLD
        jsr.w _frames
        sep #0x20
        lda.b _LAST_PAGE
        bne _darker
        rep #0x30
        ldy.w #_STEPS
_sink:
        dey
        tya
        jsr.w _text_colour
        sta.l _PALETTES + _TEXT  ; every line: a line the page left empty has no text to show
        sta.l _PALETTES + _PALETTE + _TEXT
        sta.l _PALETTES + _PALETTE * 2 + _TEXT
        sta.l _PALETTES + _PALETTE * 3 + _TEXT
        lda.w #_SINK_FRAMES
        jsr.w _frames
        cpy.w #0x0000
        bne _sink
        sep #0x20
        rts

_darker:
        dec.b _BRIGHTNESS
        jsr.w _fade_step
        lda.b _BRIGHTNESS
        bne _darker
        lda.b #_FULL_WINDOW  ; the window back, unseen: closing it waits for its IRQ
        sta.b _WINDOW_HEIGHT
        rts

_text_colour:
"""A = step (0-31) -> A = the text colour: blue, then as much red and green. M = 16 bits."""
        pha
        asl
        asl
        asl
        asl
        asl
        ora 1, s
        ora.w #_BLUE
        sta 1, s
        pla
        rts

_frames:
"""Wait A frames. M = 16 bits; A clobbered."""
        php
        sep #0x20
_frame_wait:
        jsr.w wait_for_vblank
        dec
        bne _frame_wait
        plp
        rts

_fade_step:
"""Show brightness `_BRIGHTNESS` for _FADE_FRAMES frames."""
        lda.b #_FADE_FRAMES
_frame:
        pha
        jsr.w wait_for_vblank
        lda.b _BRIGHTNESS
        sta.w ppu.INIDISP
        pla
        dec
        bne _frame
        rts
    }

_draw_ending_symbol:
    pha

    lda #0x08
    sta.b dialog_vwf.bits_left
    lda #0x4E + 24
    sta.b dialog_vwf.old_tile_pos

    lda #0x4E + 25
    sta.b dialog_vwf.tile_pos


    ldx.w #0xa2 * 17
    ldy.w #0xcc0
    jsr.w _makeptr
    jsr.w _shift_new
    jsr.w _wdisplay

    pla
    rts


; Music

_musique:
    jsr.w load_letter_inc
    sta.w sound_interrupt_param
    lda.b #0x01
    sta.w sound_interrupt

    jsr.l exec_sound_ext
    jmp.w main

_code05:
    jsr.w load_letter_inc
    xba
    lda #0x00
    xba
    asl
    asl
    asl
    tax
    stx.w dialog_pause_duration
; Count from zero with an immediate: `ldx 0x0000` is a direct-page read (D = $0600 here), and whatever sits there
; ($80 at the intro's third "Soit" dot) starts the count past the duration and skips the pause.
    ldx.w #0x0000
    stx.w dialog_pause_counter
    {
        ldx.w dialog_pause_duration
        beq skip
loop:
; wait while counter < duration: a counter that overshoots ends the pause instead of waiting for a wrap
        cpx.w dialog_pause_counter
        beq skip
        bcs loop
skip:
        ldx.w #0x0000
        stx.w dialog_pause_duration
    }
    jmp.w main


    .macro _vwf_putchar() {
        phx
        phy
        sta.b dialog_vwf.current_char
        jsr.w _makeptr
        jsr.w _shift_new
        jsr.w _wdisplay
        ply
        plx
    }

; display item or magic

_code07:
    {
        lda.w treasure_item_index

; the item's string in items_unleashed; skip its symbol byte
        jsr.l item_name_offset
        tax
        inx

; the whole name, up to its $00 ($FF is a space inside it); its menu codes drawn as the dialog's (B is 0 here)
loop:
        lda.b #0x00
        xba
        lda.l items_unleashed, x
        beq end
        phx
        tax
        lda.l name_codes, x
        plx
        _vwf_putchar()
        inx
        bra loop
end:
        lda #0x00
        jmp.w main
    }

; Shift routine

_shift_new:
    rep #0x20
    lda.w #0x0010
    sta.b dialog_vwf.counter
    sep #0x20

_boucle2:
    rep #0x20
    lda.w #0x0000
    sep #0x20
    phx
    lda.b dialog_vwf.bits_left

    cmp #0x08
    bne _shift
    plx
    phy
    txy
    lda.b [dialog_vwf.font_addr], y
    tyx
    ply
    inx
    xba
    bra _store

_shift:
    plx
    phy
    txy
    lda.b [dialog_vwf.font_addr], y
    tyx
    ply

    xba
    lda #0x00
    xba

; make jump_table_pointer
    phx
    pha
    lda.b dialog_vwf.bits_left
    asl
    tax
    pla

    rep #0x20
    jmp.w (_mul_table, x)
_mul_table:
    .dw _mul_0
    .dw _mul_1
    .dw _mul_2
    .dw _mul_3
    .dw _mul_4
    .dw _mul_5
    .dw _mul_6
    .dw _mul_7
    .dw _mul_8

_mul_8:
_mul_7:
    asl  ; 1
_mul_6:
    asl  ; 2
_mul_5:
    asl  ; 3
_mul_4:
    asl  ; 4
_mul_3:
    asl  ; 5
_mul_2:
    asl  ; 6
_mul_1:
    asl  ; 7
_mul_0:
    plx
    sep #0x20
    inx

_store:

; 2bpp colours: %11 white, %10 black, %01 window background, %00 transparent
    _TEXT_SHADOW := 1

    xba
    phx
    tyx


    pha
    ora.l WRAM, x
    sta.l WRAM, x
    pla

    pha
    ora.l WRAM + 1, x
    sta.l WRAM + 1, x
    pla

    .if _TEXT_SHADOW {
        pha
        eor.l WRAM + 3, x
        sta.l WRAM + 3, x
        pla
        pha
        eor.l WRAM + 2, x
        sta.l WRAM + 2, x
        pla
    }
    xba

    pha
    ora.l WRAM + 0x20, x
    sta.l WRAM + 0x20, x
    pla

    pha
    ora.l WRAM + 0x20 + 1, x
    sta.l WRAM + 0x20 + 1, x
    pla

    .if _TEXT_SHADOW {
        pha
        eor.l WRAM + 3 + 0x20, x
        sta.l WRAM + 3 + 0x20, x
        pla

        pha
        eor.l WRAM + 2 + 0x20, x
        sta.l WRAM + 2 + 0x20, x
        pla
    }
    txy
    plx

    iny
    iny

    dec.b dialog_vwf.counter
    beq _exit
    jmp.w _boucle2

_exit:

    rep #0x20
; the pair is read from dialog_vwf.current_char (DP)
    jsr.w dialog_get_kerning_adjustment_binary_search
    pha

    txy
    lda.b [dialog_vwf.font_addr], y
    tyx


    sep #0x20
    pha

    lda.b dialog_vwf.bits_left

    clc
    sbc.b 0x01, s

    clc
    adc.b 0x02, s

loopdec:
"""Tail of the per-glyph blit."""
    cmp #0x00
    bmi coupe
    beq coupe

    sta.b dialog_vwf.bits_left
    pla
    pla
    pla
    rts

coupe:
"""Glyph crossed a tile boundary: bump dialog_vwf.tile_pos."""
    clc
    adc #0x08
    inc.b dialog_vwf.tile_pos
    bra loopdec


vwf_shift_table:
"""8-bit shift mask table indexed by dialog_vwf.bits_left."""
    .db 0b00000000  ; dummy entry = 0
    .db 0b00000010  ; 1
    .db 0b00000100  ; 2
    .db 0b00001000  ; 3
    .db 0b00010000  ; 4
    .db 0b00100000  ; 5
    .db 0b01000000  ; 6
    .db 0b10000000  ; 7
    .db 0b10000000  ; 8

setup_font_ext:
"""RTL wrapper around setup_font for cross-bank callers."""
    jsr.w setup_font
    rtl

setup_font:
"""Load the 24-bit address of font A from font_table."""
; A: font index
    {
        phx
        pha
        asl
        clc
        adc 0x01, s
        xba
        lda #0
        xba
        tax
        pla

        rep #0x20
        lda.l font_table, x
        sta.b dialog_vwf.font_addr
        sep #0x20

        lda.l font_table + 2, x
        sta.b dialog_vwf.font_addr + 2
        plx
        rts
    }

; Build font pointer

_makeptr:
    pha

    ldx.w #0x0000
    ldy.w #0x0000
    lda.b dialog_vwf.current_char
    xba
    lda #0x00
    xba
    rep #0x20
    pha
    asl
    asl
    asl
    asl
    adc.b 0x01, s
    tax
    pla
    lda.w #0x0000
    sep #0x20

    lda.b dialog_vwf.tile_pos
    sta.b dialog_vwf.old_tile_pos
    rep #0x20
    asl
    asl
    asl
    asl
    asl
    sta.b dialog_vwf.old_tile_pos
    tay
    sep #0x20
    pla
    rts


; Clear the dialog tile buffer

_clr:
    {
        phx
        ldx.w #0x0000
solid_bg_loop:
        lda.b #0xff
        sta.l WRAM, x
        inx

        lda.b #0x00
        sta.l WRAM, x
        inx
        cpx.w #0x0D10

        bne solid_bg_loop


transparent_bg_loop:
        lda.b #0x00
        sta.l WRAM, x
        inx
        cpx.w #0x0D20
        bne transparent_bg_loop

        plx
        rts
    }

_wait_key_up:
    lda.l 0x000602
    bne _wait_key_up
    lda.l 0x000603
    bne _wait_key_up
    rts

_wait_key_down:
    {
        ACTION_BUTTON := 0x80
        lda.l 0x000602
        bit #ACTION_BUTTON  ; Action button
        bne exit
        wai
        bra _wait_key_down
exit:
        rts
    }

; Wait for joypad 1

_waitpad:
    {
        pha
        lda.b no_wait_for_action
        cmp.b #WHOLE_PAGES
        beq end  ; shown and faded out already: only clear
        cmp.b #0x00
        bne nowaitpad

        jsr.w _wait_key_up
        jsr.w _wait_key_down
        bra end


nowaitpad:
        lda.b #0x30
        {
loop:
            jsr.w wait_for_vblank
            dec
            bne loop
        }
end:
        pla
        jsr.w _clr
        lda.b #0x00
        sta.l window_map_sent  ; the next page's first letter sends the tilemap again
        vblank_upload_push(WRAM, _vram_tile_set_pointer, 0x0690)
        jsr.w vblank_upload.wait
        vblank_upload_push(WRAM + 0x348, _vram_tile_set_pointer + 0x348, 0x0690)
        jsr.w vblank_upload.wait
        rts
    }

_wdisplay:
    php  ; any width on entry, A kept
    sep #0x20
    pha
    lda.b no_wait_for_action
    cmp.b #WHOLE_PAGES
    bcc _letter_by_letter  ; WHOLE_PAGES and SCROLL_LINES render unseen
    jmp.w _whole_page
_letter_by_letter:
    pla
    plp
    php  ; the letter's tiles, with the window's tilemap on a page's first letter, in the next vblank
    rep #0x30
    pha
    phx
    phy
    lda.w #0x00FF & ( WRAM >> 16 )
    sta.l vblank_uploads.bank
    lda.b dialog_vwf.old_tile_pos
    lsr  ; VRAM word address
    clc
    adc.w #_vram_tile_set_pointer
    tay
    lda.b dialog_vwf.old_tile_pos
    clc
    adc.w #WRAM & 0xFFFF
    tax
    lda.w #0x0040
    jsr.w vblank_upload.push
    ply
    plx
    pla
    plp
    sep #0x20
    lda.l window_map_sent
    beq _send_map
    jsr.w vblank_upload.wait  ; the tilemap is there already: the letter's tiles alone
    bra window

_send_map:
    lda.b #0x01
    sta.l window_map_sent
    lda.b no_wait_for_action
    bne _nowindow
    vblank_upload_push(_winmap, _vram_tile_map_pointer, _endwinmap - _winmap)
    jsr.w vblank_upload.wait
    bra window

_nowindow:
    vblank_upload_push(_intromap, _vram_tile_map_pointer, _endintromap - _intromap)
    jsr.w vblank_upload.wait
    bra window

_whole_page:
; the page shows whole, from `_waitpad`
    pla
    plp
    rts

window:
"""Post-DMA window-display tail."""
    {
        lda.b dialog_vwf.current_char
        cmp #0xFF
        beq no_char_wait
        wai  ; wait for interrupts
        lda.b no_wait_for_action  ; add extra wait when in "story telling".
        beq no_char_wait
        jsr.w wait_for_vblank
        jsr.w wait_for_vblank
no_char_wait:
    }
    rts


_winmap:
    .if _TEXT_SHADOW {
        _last_character_palette := 2
        .dw 0x2000, 0x2000, 0x2019, 0x2500, 0x2502, 0x2504, 0x2506, 0x2508, 0x250A, 0x250C, 0x250E, 0x2510, 0x2512, 0x2514, 0x2516, 0x2518, 0x251A, 0x251C, 0x251E, 0x2520, 0x2522, 0x2524, 0x2526, 0x2528, 0x252A, 0x252C, 0x252E, 0x2530, 0x2532, 0x201A, 0x2000, 0x2000  ; noqa: E501
        .dw 0x2000, 0x2000, 0x2019, 0x2501, 0x2503, 0x2505, 0x2507, 0x2509, 0x250B, 0x250D, 0x250F, 0x2511, 0x2513, 0x2515, 0x2517, 0x2519, 0x251B, 0x251D, 0x251F, 0x2521, 0x2523, 0x2525, 0x2527, 0x2529, 0x252B, 0x252D, 0x252F, 0x2531, 0x2533, 0x201A, 0x2000, 0x2000  ; noqa: E501
        .dw 0x2000, 0x2000, 0x2019, 0x2534, 0x2536, 0x2538, 0x253A, 0x253C, 0x253E, 0x2540, 0x2542, 0x2544, 0x2546, 0x2548, 0x254A, 0x254C, 0x254E, 0x2550, 0x2552, 0x2554, 0x2556, 0x2558, 0x255A, 0x255C, 0x255E, 0x2560, 0x2562, 0x2564, 0x2566, 0x201A, 0x2000, 0x2000  ; noqa: E501
        .dw 0x2000, 0x2000, 0x2019, 0x2535, 0x2537, 0x2539, 0x253B, 0x253D, 0x253F, 0x2541, 0x2543, 0x2545, 0x2547, 0x2549, 0x254B, 0x254D, 0x254F, 0x2551, 0x2553, 0x2555, 0x2557, 0x2559, 0x255B, 0x255D, 0x255F, 0x2561, 0x2563, 0x2565, 0x2567, 0x201A, 0x2000, 0x2000  ; noqa: E501
        .dw 0x2000, 0x2000, 0x2019, 0x2568, 0x256A, 0x256C, 0x256E, 0x2570, 0x2572, 0x2574, 0x2576, 0x2578, 0x257A, 0x257C, 0x257E, 0x2580, 0x2582, 0x2584, 0x2586, 0x2588, 0x258A, 0x258C, 0x258E, 0x2590, 0x2592, 0x2594, 0x2596, 0x2598, 0x259A, 0x201A, 0x2000, 0x2000  ; noqa: E501
        .dw 0x2000, 0x2000, 0x2019, 0x2569, 0x256B, 0x256D, 0x256F, 0x2571, 0x2573, 0x2575, 0x2577, 0x2579, 0x257B, 0x257D, 0x257F, 0x2581, 0x2583, 0x2585, 0x2587, 0x2589, 0x258B, 0x258D, 0x258F, 0x2591, 0x2593, 0x2595, 0x2597, 0x2599, 0x259B, 0x201A, 0x2000, 0x2000  ; noqa: E501
        .dw 0x2000, 0x2000, 0x2019, 0x259C, 0x259E, 0x25A0, 0x25A2, 0x25A4, 0x25A6, 0x25A8, 0x25AA, 0x25AC, 0x25AE, 0x25B0, 0x25B2, 0x25B4, 0x25B6, 0x25B8, 0x25BA, 0x25BC, 0x25BE, 0x25C0, 0x25C2, 0x25C4, 0x25C6, 0x25C8, 0x25CA, 0x25CC, ( 0x21CE + ( _last_character_palette << 10 ) ), 0x201A, 0x2000, 0x2000  ; noqa: E501
        .dw 0x2000, 0x2000, 0x2019, 0x259D, 0x259F, 0x25A1, 0x25A3, 0x25A5, 0x25A7, 0x25A9, 0x25AB, 0x25AD, 0x25AF, 0x25B1, 0x25B3, 0x25B5, 0x25B7, 0x25B9, 0x25BB, 0x25BD, 0x25BF, 0x25C1, 0x25C3, 0x25C5, 0x25C7, 0x25C9, 0x25CB, 0x25CD, ( 0x21CF + ( _last_character_palette << 10 ) ), 0x201A, 0x2000, 0x2000  ; noqa: E501
    } else {
        .dw 0x2000, 0x2000, 0x2019, 0x2100, 0x2102, 0x2104, 0x2106, 0x2108, 0x210A, 0x210C, 0x210E, 0x2110, 0x2112, 0x2114, 0x2116, 0x2118, 0x211A, 0x211C, 0x211E, 0x2120, 0x2122, 0x2124, 0x2126, 0x2128, 0x212A, 0x212C, 0x212E, 0x2130, 0x2132, 0x201A, 0x2000, 0x2000  ; noqa: E501
        .dw 0x2000, 0x2000, 0x2019, 0x2101, 0x2103, 0x2105, 0x2107, 0x2109, 0x210B, 0x210D, 0x210F, 0x2111, 0x2113, 0x2115, 0x2117, 0x2119, 0x211B, 0x211D, 0x211F, 0x2121, 0x2123, 0x2125, 0x2127, 0x2129, 0x212B, 0x212D, 0x212F, 0x2131, 0x2133, 0x201A, 0x2000, 0x2000  ; noqa: E501
        .dw 0x2000, 0x2000, 0x2019, 0x2134, 0x2136, 0x2138, 0x213A, 0x213C, 0x213E, 0x2140, 0x2142, 0x2144, 0x2146, 0x2148, 0x214A, 0x214C, 0x214E, 0x2150, 0x2152, 0x2154, 0x2156, 0x2158, 0x215A, 0x215C, 0x215E, 0x2160, 0x2162, 0x2164, 0x2166, 0x201A, 0x2000, 0x2000  ; noqa: E501
        .dw 0x2000, 0x2000, 0x2019, 0x2135, 0x2137, 0x2139, 0x213B, 0x213D, 0x213F, 0x2141, 0x2143, 0x2145, 0x2147, 0x2149, 0x214B, 0x214D, 0x214F, 0x2151, 0x2153, 0x2155, 0x2157, 0x2159, 0x215B, 0x215D, 0x215F, 0x2161, 0x2163, 0x2165, 0x2167, 0x201A, 0x2000, 0x2000  ; noqa: E501
        .dw 0x2000, 0x2000, 0x2019, 0x2168, 0x216A, 0x216C, 0x216E, 0x2170, 0x2172, 0x2174, 0x2176, 0x2178, 0x217A, 0x217C, 0x217E, 0x2180, 0x2182, 0x2184, 0x2186, 0x2188, 0x218A, 0x218C, 0x218E, 0x2190, 0x2192, 0x2194, 0x2196, 0x2198, 0x219A, 0x201A, 0x2000, 0x2000  ; noqa: E501
        .dw 0x2000, 0x2000, 0x2019, 0x2169, 0x216B, 0x216D, 0x216F, 0x2171, 0x2173, 0x2175, 0x2177, 0x2179, 0x217B, 0x217D, 0x217F, 0x2181, 0x2183, 0x2185, 0x2187, 0x2189, 0x218B, 0x218D, 0x218F, 0x2191, 0x2193, 0x2195, 0x2197, 0x2199, 0x219B, 0x201A, 0x2000, 0x2000  ; noqa: E501
        .dw 0x2000, 0x2000, 0x2019, 0x219C, 0x219E, 0x21A0, 0x21A2, 0x21A4, 0x21A6, 0x21A8, 0x21AA, 0x21AC, 0x21AE, 0x21B0, 0x21B2, 0x21B4, 0x21B6, 0x21B8, 0x21BA, 0x21BC, 0x21BE, 0x21C0, 0x21C2, 0x21C4, 0x21C6, 0x21C8, 0x21CA, 0x21CC, 0x21CE, 0x201A, 0x2000, 0x2000  ; noqa: E501
        .dw 0x2000, 0x2000, 0x2019, 0x219D, 0x219F, 0x21A1, 0x21A3, 0x21A5, 0x21A7, 0x21A9, 0x21AB, 0x21AD, 0x21AF, 0x21B1, 0x21B3, 0x21B5, 0x21B7, 0x21B9, 0x21BB, 0x21BD, 0x21BF, 0x21C1, 0x21C3, 0x21C5, 0x21C7, 0x21C9, 0x21CB, 0x21CD, 0x21CF, 0x201A, 0x2000, 0x2000  ; noqa: E501
    }

_endwinmap:

_intromap:
    .dw 0x2000, 0x2000, 0x2000, 0x2100, 0x2102, 0x2104, 0x2106, 0x2108, 0x210A, 0x210C, 0x210E, 0x2110, 0x2112, 0x2114, 0x2116, 0x2118, 0x211A, 0x211C, 0x211E, 0x2120, 0x2122, 0x2124, 0x2126, 0x2128, 0x212A, 0x212C, 0x212E, 0x2130, 0x2132, 0x2000, 0x2000, 0x2000  ; noqa: E501
    .dw 0x2000, 0x2000, 0x2000, 0x2101, 0x2103, 0x2105, 0x2107, 0x2109, 0x210B, 0x210D, 0x210F, 0x2111, 0x2113, 0x2115, 0x2117, 0x2119, 0x211B, 0x211D, 0x211F, 0x2121, 0x2123, 0x2125, 0x2127, 0x2129, 0x212B, 0x212D, 0x212F, 0x2131, 0x2133, 0x2000, 0x2000, 0x2000  ; noqa: E501
    .dw 0x2000, 0x2000, 0x2000, 0x2134, 0x2136, 0x2138, 0x213A, 0x213C, 0x213E, 0x2140, 0x2142, 0x2144, 0x2146, 0x2148, 0x214A, 0x214C, 0x214E, 0x2150, 0x2152, 0x2154, 0x2156, 0x2158, 0x215A, 0x215C, 0x215E, 0x2160, 0x2162, 0x2164, 0x2166, 0x2000, 0x2000, 0x2000  ; noqa: E501
    .dw 0x2000, 0x2000, 0x2000, 0x2135, 0x2137, 0x2139, 0x213B, 0x213D, 0x213F, 0x2141, 0x2143, 0x2145, 0x2147, 0x2149, 0x214B, 0x214D, 0x214F, 0x2151, 0x2153, 0x2155, 0x2157, 0x2159, 0x215B, 0x215D, 0x215F, 0x2161, 0x2163, 0x2165, 0x2167, 0x2000, 0x2000, 0x2000  ; noqa: E501
    .dw 0x2000, 0x2000, 0x2000, 0x2168, 0x216A, 0x216C, 0x216E, 0x2170, 0x2172, 0x2174, 0x2176, 0x2178, 0x217A, 0x217C, 0x217E, 0x2180, 0x2182, 0x2184, 0x2186, 0x2188, 0x218A, 0x218C, 0x218E, 0x2190, 0x2192, 0x2194, 0x2196, 0x2198, 0x219A, 0x2000, 0x2000, 0x2000  ; noqa: E501
    .dw 0x2000, 0x2000, 0x2000, 0x2169, 0x216B, 0x216D, 0x216F, 0x2171, 0x2173, 0x2175, 0x2177, 0x2179, 0x217B, 0x217D, 0x217F, 0x2181, 0x2183, 0x2185, 0x2187, 0x2189, 0x218B, 0x218D, 0x218F, 0x2191, 0x2193, 0x2195, 0x2197, 0x2199, 0x219B, 0x2000, 0x2000, 0x2000  ; noqa: E501
    .dw 0x2000, 0x2000, 0x2000, 0x219C, 0x219E, 0x21A0, 0x21A2, 0x21A4, 0x21A6, 0x21A8, 0x21AA, 0x21AC, 0x21AE, 0x21B0, 0x21B2, 0x21B4, 0x21B6, 0x21B8, 0x21BA, 0x21BC, 0x21BE, 0x21C0, 0x21C2, 0x21C4, 0x21C6, 0x21C8, 0x21CA, 0x21CC, 0x21CE, 0x2000, 0x2000, 0x2000  ; noqa: E501
    .dw 0x2000, 0x2000, 0x2000, 0x219D, 0x219F, 0x21A1, 0x21A3, 0x21A5, 0x21A7, 0x21A9, 0x21AB, 0x21AD, 0x21AF, 0x21B1, 0x21B3, 0x21B5, 0x21B7, 0x21B9, 0x21BB, 0x21BD, 0x21BF, 0x21C1, 0x21C3, 0x21C5, 0x21C7, 0x21C9, 0x21CB, 0x21CD, 0x21CF, 0x2000, 0x2000, 0x2000  ; noqa: E501

_endintromap:

_legendmap:
; _intromap with a palette per line: the legend reveals its lines one at a time
    .dw 0x2000, 0x2000, 0x2000, 0x2100, 0x2102, 0x2104, 0x2106, 0x2108, 0x210A, 0x210C, 0x210E, 0x2110, 0x2112, 0x2114, 0x2116, 0x2118, 0x211A, 0x211C, 0x211E, 0x2120, 0x2122, 0x2124, 0x2126, 0x2128, 0x212A, 0x212C, 0x212E, 0x2130, 0x2132, 0x2000, 0x2000, 0x2000  ; noqa: E501
    .dw 0x2000, 0x2000, 0x2000, 0x2101, 0x2103, 0x2105, 0x2107, 0x2109, 0x210B, 0x210D, 0x210F, 0x2111, 0x2113, 0x2115, 0x2117, 0x2119, 0x211B, 0x211D, 0x211F, 0x2121, 0x2123, 0x2125, 0x2127, 0x2129, 0x212B, 0x212D, 0x212F, 0x2131, 0x2133, 0x2000, 0x2000, 0x2000  ; noqa: E501
    .dw 0x2000, 0x2000, 0x2000, 0x2534, 0x2536, 0x2538, 0x253A, 0x253C, 0x253E, 0x2540, 0x2542, 0x2544, 0x2546, 0x2548, 0x254A, 0x254C, 0x254E, 0x2550, 0x2552, 0x2554, 0x2556, 0x2558, 0x255A, 0x255C, 0x255E, 0x2560, 0x2562, 0x2564, 0x2566, 0x2000, 0x2000, 0x2000  ; noqa: E501
    .dw 0x2000, 0x2000, 0x2000, 0x2535, 0x2537, 0x2539, 0x253B, 0x253D, 0x253F, 0x2541, 0x2543, 0x2545, 0x2547, 0x2549, 0x254B, 0x254D, 0x254F, 0x2551, 0x2553, 0x2555, 0x2557, 0x2559, 0x255B, 0x255D, 0x255F, 0x2561, 0x2563, 0x2565, 0x2567, 0x2000, 0x2000, 0x2000  ; noqa: E501
    .dw 0x2000, 0x2000, 0x2000, 0x2968, 0x296A, 0x296C, 0x296E, 0x2970, 0x2972, 0x2974, 0x2976, 0x2978, 0x297A, 0x297C, 0x297E, 0x2980, 0x2982, 0x2984, 0x2986, 0x2988, 0x298A, 0x298C, 0x298E, 0x2990, 0x2992, 0x2994, 0x2996, 0x2998, 0x299A, 0x2000, 0x2000, 0x2000  ; noqa: E501
    .dw 0x2000, 0x2000, 0x2000, 0x2969, 0x296B, 0x296D, 0x296F, 0x2971, 0x2973, 0x2975, 0x2977, 0x2979, 0x297B, 0x297D, 0x297F, 0x2981, 0x2983, 0x2985, 0x2987, 0x2989, 0x298B, 0x298D, 0x298F, 0x2991, 0x2993, 0x2995, 0x2997, 0x2999, 0x299B, 0x2000, 0x2000, 0x2000  ; noqa: E501
    .dw 0x2000, 0x2000, 0x2000, 0x2D9C, 0x2D9E, 0x2DA0, 0x2DA2, 0x2DA4, 0x2DA6, 0x2DA8, 0x2DAA, 0x2DAC, 0x2DAE, 0x2DB0, 0x2DB2, 0x2DB4, 0x2DB6, 0x2DB8, 0x2DBA, 0x2DBC, 0x2DBE, 0x2DC0, 0x2DC2, 0x2DC4, 0x2DC6, 0x2DC8, 0x2DCA, 0x2DCC, 0x2DCE, 0x2000, 0x2000, 0x2000  ; noqa: E501
    .dw 0x2000, 0x2000, 0x2000, 0x2D9D, 0x2D9F, 0x2DA1, 0x2DA3, 0x2DA5, 0x2DA7, 0x2DA9, 0x2DAB, 0x2DAD, 0x2DAF, 0x2DB1, 0x2DB3, 0x2DB5, 0x2DB7, 0x2DB9, 0x2DBB, 0x2DBD, 0x2DBF, 0x2DC1, 0x2DC3, 0x2DC5, 0x2DC7, 0x2DC9, 0x2DCB, 0x2DCD, 0x2DCF, 0x2000, 0x2000, 0x2000  ; noqa: E501
_endlegendmap:


    _gils_window_size := 10

gils_window_tilemap_1:
"""Top-edge tilemap row for the gil-count window."""
    .dw 0, 0
    .db 0x16, 0x20
    fill_value(0x2017, _gils_window_size - 2)
    .db 0x18, 0x20

gils_window_tilemap_2:
"""Filler row for the gil-count window interior."""
    .dw 0, 0

    .db 0x19, 0x20
    fill_value(0x20ff, _gils_window_size - 2)
    .db 0x1a, 0x20

gils_window_tilemap_3:
"""Second filler row for the gil-count window."""
    .dw 0, 0

    .db 0x19, 0x20
    fill_value(0x20ff, _gils_window_size - 2)
    .db 0x1a, 0x20

gils_window_tilemap_4:
"""Gils caption row for the gil-count window."""
    .dw 0, 0

    .db 0x19, 0x20
    fill_value(0x20ff, _gils_window_size - 2)
    .db 0x1a, 0x20

    fill_value(0x0000, 0x16)

    .db 0x19, 0x20
    dialog_label_gils()  ; _gils_window_size - 2 cells, pre-rendered in the small VWF

    .db 0x1a, 0x20  ; "gil"
    fill_value(0x0000, 0x16)
    .db 0x1b, 0x20
    fill_value(0x201c, _gils_window_size - 2)
    .db 0x1d, 0x20

gils_window_tilemap_4_end:
"""End-of-data marker for gils_window_tilemap_4."""
}
